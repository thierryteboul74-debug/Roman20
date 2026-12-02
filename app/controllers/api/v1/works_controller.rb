# API JSON de la page SANDPIT (/sandpit, application React de frontend/) : livres, chapitres et résumés,
# passages, questions. Réservée aux utilisateurs connectés (voir Api::V1::BaseController).
# Chaque question posée est un appel payant (≈ 0,002 à 0,004 $), plafonné par le budget (ai_budgets).
module Api
  module V1
    class WorksController < BaseController
      before_action :set_book, except: :index
      rescue_from AiBudget::Exceeded do |e|
        render json: { error: "Budget IA atteint : #{e.message}" }, status: :payment_required
      end
      rescue_from Roman::Rag::Answerer::NoActiveGraph do |e|
        render json: { error: e.message }, status: :unprocessable_entity
      end

      # GET /api/v1/works : livres interrogeables (graphe actif) et statistiques du corpus.
      def index
        books = Book.joins(:graph_versions).merge(GraphVersion.active).includes(:author).distinct
        render json: books.map { |book| work_json(book) }
      end

      # GET /api/v1/works/:id
      def show = render(json: work_json(@book))

      # GET /api/v1/works/:id/suggestions : questions de la campagne d'évaluation, par famille.
      # Les questions de la campagne ne valent que pour SON livre (clé `book` du fichier) : aucune pour les autres.
      def suggestions
        campaign = YAML.load_file(Rails.root.join("evaluation/questions_tour_du_monde_v1.yml"))
        return render json: { families: {}, questions: [] } unless same_title?(campaign["book"], @book.title)

        render json: { families: campaign["families"], questions: campaign["questions"] }
      end

      # GET /api/v1/works/:id/chapters : chapitres avec résumé structuré et résumés d'épisodes (macro).
      def chapters
        corpus = graph.corpus_version
        chapter_summaries = Roman::Rag::Retriever.chapter_summaries(corpus).chapters.index_by(&:chapter_id)
        macros = Roman::Rag::Retriever.macro_summaries(corpus).includes(:chunk).group_by { |m| m.chunk.chapter_id }
        synopsis = Roman::Rag::Retriever.chapter_summaries(corpus).book.first
        render json: {
          synopsis: synopsis && summary_json(synopsis, "R"),
          chapters: corpus.chapters.map do |chapter|
            summary = chapter_summaries[chapter.id]
            { id: chapter.id, position: chapter.position, title: chapter.title,
              summary: summary && summary_json(summary, "C#{summary.position}"),
              episodes: Array(macros[chapter.id]).sort_by { |m| m.chunk.start_char }
                                                .map { |m| summary_json(m, "M#{m.chunk.position}") } }
          end
        }
      end

      # GET /api/v1/works/:id/chunks/:chunk_id : texte intégral d'un passage (tiroir des sources).
      def chunk
        chunk = graph.corpus_version.chunks.includes(:chapter, :parent).find(params[:chunk_id])
        render json: { id: chunk.id, level: chunk.level, position: chunk.position, chapter: chunk.chapter&.title,
                       pages: pages(chunk), text: chunk.content, parent_id: chunk.parent_id,
                       parent_level: chunk.parent&.level }
      end

      # POST /api/v1/works/:id/ask { question, chat_id? } : réponse RAG + GraphRAG et TOUT le contexte utilisé.
      def ask
        question = params.require(:question).to_s.strip
        chat = conversation
        spent_before = AiBudget.current.reload.spent_usd
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        answerer = Roman::Rag::Answerer.new(chat)
        answer = answerer.call(question)
        render json: answer_json(question, chat, answer, answerer, started, spent_before)
      end

      private

      def set_book = (@book = Book.find(params[:id]))

      def graph = (@graph ||= @book.active_graph_version or raise Roman::Rag::Answerer::NoActiveGraph, "aucun graphe actif")

      # Conversation de l'utilisateur connecté (suite d'un échange, ou nouvelle conversation « Sandpit »).
      def conversation
        chats = current_user.chats.where(book: @book)
        return chats.find(params[:chat_id]) if params[:chat_id].present?

        chats.create!(title: "Sandpit — #{Time.current.strftime('%d/%m %H:%M')}")
      end

      def pages(chunk) = [chunk.page_start, chunk.page_end].compact.uniq.join("–")

      def same_title?(left, right)
        normalize = ->(title) { I18n.transliterate(title.to_s).downcase.gsub(/[^a-z0-9]+/, " ").strip }
        normalize.call(left) == normalize.call(right)
      end

      def work_json(book)
        graph = book.active_graph_version
        corpus = graph&.corpus_version
        summaries = corpus ? corpus.corpus_summaries.group(:level).count : {}
        { id: book.id, title: book.title, author: [book.author&.first_name, book.author&.last_name].compact.join(" "),
          graph_id: graph&.id, consolidation: graph&.consolidation_model,
          corpus: corpus && { id: corpus.id, version: corpus.version, chapters: corpus.chapters.count,
                              pages: corpus.chunks.maximum(:page_end), chunks: corpus.chunks.group(:level).count },
          entities: graph&.entities&.count, relations: graph&.relations&.count, summaries: summaries,
          budget: budget_json }
      end

      def budget_json
        budget = AiBudget.current
        { spent_usd: budget.spent_usd.to_f.round(4), cap_usd: budget.cap_usd.to_f }
      end

      def summary_json(summary, label)
        chunk = summary.chunk
        { label: label, id: summary.id, level: summary.level, content: summary.content, structured: summary.structured,
          chapter: summary.chapter&.title || chunk&.chapter&.title, pages: chunk && pages(chunk), chunk_id: chunk&.id }
      end

      def answer_json(question, chat, answer, answerer, started, spent_before)
        context = answerer.last_context
        retrieval = answerer.last_retrieval
        analysis = retrieval.analysis
        { question: question, answer: answer.content, chat_id: chat.id, message_id: answer.id,
          seconds: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1),
          cost_usd: (AiBudget.current.reload.spent_usd - spent_before).to_f.round(6), budget: budget_json,
          analysis: { intent: analysis.intent, scope: analysis.scope, keywords: analysis.keywords, profile: context.profile },
          channels: retrieval.active_channels,
          entities: retrieval.entity_matches.map { |m| { alias: m.normalized_alias, entity_id: m.entity_id } },
          passages: context.passages.each_with_index.map do |(chunk, unit), i|
            { label: "S#{i + 1}", chunk_id: chunk.id, level: chunk.level, chapter: chunk.chapter&.title,
              pages: pages(chunk), text: chunk.content, rrf: unit.rrf_score, rerank: unit.rerank_score,
              final: unit.final_score, ranks: unit.channels }
          end,
          summaries: [context.synopsis && summary_json(context.synopsis, "R"),
                      *context.summaries.map { |s| summary_json(s, "C#{s.position}") },
                      *context.macro_summaries.map { |s| summary_json(s, "M#{s.chunk.position}") }].compact,
          facts: context.facts.each_with_index.map do |r, i|
            evidence = r.relation_evidences.first
            { label: "F#{i + 1}", relation_id: r.id, subject_id: r.subject_entity_id, object_id: r.object_entity_id,
              subject: r.subject_entity.name, predicate: r.predicate.label,
              object: r.object_entity.name, confidence: r.confidence_score.to_f.round(1),
              assertion: r.assertion_type, quote: evidence&.quote, chunk_id: evidence&.chunk_id }
          end,
          timeline: context.timeline.map { |s| { label: s.label, chapter: s.chapter, text: s.text } },
          itinerary: context.itinerary.map { |s| { place: s.label, chapter: s.chapter } } }
      end
    end
  end
end
