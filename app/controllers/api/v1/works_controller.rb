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

      # POST /api/v1/works/:id/ask { question, chat_id?, fresh? } : réponse RAG + GraphRAG et TOUT le contexte utilisé.
      # Une question autonome déjà résolue sur ce graphe est resservie (cached: true, sans appel au modèle de
      # réponse) ; fresh: true (« Régénérer ») force un nouveau calcul.
      def ask
        question = params.require(:question).to_s.strip
        chat = conversation
        spent_before = AiBudget.current.reload.spent_usd
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        answerer = Roman::Rag::Answerer.new(chat)
        answer = answerer.call(question, fresh: ActiveModel::Type::Boolean.new.cast(params[:fresh]) == true)
        record_question(question, chat, answer, answerer)
        render json: answer_json(question, chat, answer, answerer, started, spent_before)
      end

      # GET /api/v1/works/:id/answers/:message_id : rouvre une réponse CONSERVÉE du lecteur (épingle de question
      # sur la carte), avec le contexte qui l'a produite. Aucun appel IA.
      def answer
        message = Message.joins(:chat).merge(current_user.chats.where(book: @book)).find(params[:message_id])
        record = AnswerRecordUse.find_by!(message_id: message.id).answer_record
        question = message.chat.messages.where(role: "user").where(id: ...message.id).order(:id).last&.content
        render json: { question: question || record.question, answer: message.content, chat_id: message.chat_id,
                       message_id: message.id, seconds: 0, cost_usd: 0.0, budget: budget_json, cached: true,
                       reopened: true, answer_record_id: record.id,
                       cache: { level: "reopened", reuse_count: record.reuse_count, saved_usd: record.cost_usd.to_f.round(6),
                                computed_at: record.created_at } }
          .merge(record.payload.except("entity_order").symbolize_keys)
      end

      # POST /api/v1/works/:id/feedback { message_id, value: up | down | none } : avis du lecteur sur une réponse.
      # Une réponse jugée mauvaise est retirée du partage (answer_records.revoked_at), jamais supprimée.
      def feedback
        message = Message.joins(:chat).merge(current_user.chats.where(book: @book)).find(params.require(:message_id))
        use = AnswerRecordUse.find_by!(message_id: message.id)
        value = { "up" => 1, "down" => -1 }[params[:value].to_s]
        use.give_feedback!(value)
        record = use.answer_record.reload
        render json: { message_id: message.id, feedback: params[:value].to_s, revoked: record.revoked?,
                       feedback_up: record.feedback_up, feedback_down: record.feedback_down }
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

      def summary_json(summary, label) = Roman::Rag::AnswerPayload.summary(summary, label)

      def answer_json(question, chat, answer, answerer, started, spent_before)
        hit = answerer.last_hit
        record = answerer.last_record
        { question: question, answer: answer.content, chat_id: chat.id, message_id: answer.id,
          seconds: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1),
          cost_usd: (AiBudget.current.reload.spent_usd - spent_before).to_f.round(6), budget: budget_json,
          cached: hit.present?,
          cache: hit && { level: hit.level, similarity: hit.similarity, verified: hit.verified,
                          reuse_count: record.reuse_count + 1, saved_usd: record.cost_usd.to_f.round(6),
                          computed_at: record.created_at },
          answer_record_id: record&.id }.merge(answerer.last_payload.symbolize_keys)
      end

      # Journal d'exploration : la question et les entités / relations mobilisées par la réponse.
      def record_question(question, chat, answer, answerer)
        payload = answerer.last_payload || {}
        facts = Array(payload["facts"])
        entity_ids = (Array(payload["entities"]).pluck("entity_id") + facts.pluck("subject_id") +
                      facts.pluck("object_id")).compact.uniq
        ExplorationEvent.create!(user: current_user, book: @book, graph_version: @book.active_graph_version, chat: chat,
                                 message: answer, kind: "question_asked",
                                 payload: { question: question,
                                            entity_ids: entity_ids, relation_ids: facts.pluck("relation_id").compact,
                                            cached: answerer.last_hit.present? })
      rescue StandardError => e
        Rails.logger.warn("[exploration] question non journalisée : #{e.class} #{e.message}")
      end
    end
  end
end
