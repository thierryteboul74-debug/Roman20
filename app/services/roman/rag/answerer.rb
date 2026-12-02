# Répond à une question du chatbot avec RAG + GraphRAG, et enregistre les sources de la réponse.
#   1. recherche hybride, regroupement en unités méso, rerank (Retriever, Reranker) ;
#   2. contexte selon le profil de la question (ContextBuilder) : passages méso/macro, résumés de
#      chapitres, synopsis, faits, chronologie des relations et itinéraire tirés du graphe ;
#   3. génération par le modèle conversationnel (RubyLLM.chat ; question et réponse enregistrées dans `messages`,
#      comme le fait ChatResponseJob : les modèles Chat et Message de l'équipe n'utilisent pas acts_as_chat) ;
#   4. message_sources : passages, résumés et relations utilisés (rang, scores, canaux, profil).
module Roman
  module Rag
    class Answerer
      class NoActiveGraph < StandardError; end

      HISTORY_LIMIT = 20 # messages précédents de la conversation transmis au modèle

      # Contexte réellement envoyé au modèle lors du dernier appel (banc de test, API de développement).
      attr_reader :last_context, :last_retrieval

      def initialize(chat, gateway: Roman::Ai::Gateway.new, responder: nil)
        @chat = chat
        @gateway = gateway
        @responder = responder || Roman::Ai.chat_responder || method(:ruby_llm_responder)
      end

      def call(question)
        graph = @chat.book.active_graph_version or raise NoActiveGraph, "aucun graphe actif pour ce livre"
        retrieval = Retriever.new(graph, chat: @chat, gateway: @gateway).call(question,
                                                                              preferred_entity_ids: previous_entities)
        ranked = Reranker.new(chat: @chat, gateway: @gateway).call(question, retrieval.candidates,
                                                                   intent: retrieval.analysis.intent)
        context = ContextBuilder.new(retrieval, ranked).call
        @last_context = context
        @last_retrieval = retrieval
        answer = generate(instructions(graph, context), question, context.max_output_tokens)
        save_sources(answer, graph, context, retrieval)
        answer
      end

      private

      def generate(instructions, question, max_output_tokens)
        settings = RomanAi.config.chat
        entry = AiBudget.current.reserve!(
          idempotency_key: "conversation:chat_answer:#{@chat.id}:#{SecureRandom.uuid}", scope: "conversation",
          purpose: "chat_answer", model: settings.model, est_input_tokens: @gateway.estimate_tokens(instructions + question),
          est_output_tokens: max_output_tokens, chat_id: @chat.id
        )
        @max_output_tokens = max_output_tokens
        answer, tokens = @responder.call(@chat, instructions, question)
        entry.settle!(input_tokens: tokens[:input].to_i, output_tokens: tokens[:output].to_i)
        answer
      rescue StandardError => e
        entry&.reload&.status == "reserved" && entry.release!(error_code: e.class.name.truncate(60))
        raise
      end

      # Génération réelle : historique de la conversation + question envoyés au modèle (RubyLLM.chat),
      # puis question et réponse enregistrées dans `messages` (rôles user / assistant de l'équipe).
      def ruby_llm_responder(chat, instructions, question)
        settings = RomanAi.config.chat
        history = chat.messages.where.not(content: [nil, ""]).order(:id).last(HISTORY_LIMIT)
        chat.messages.create!(role: "user", content: question)
        llm = RubyLLM.chat(model: settings.model).with_instructions(instructions)
                     .with_max_output_tokens(@max_output_tokens || settings.max_output_tokens)
        history.each { |message| llm.add_message(role: message.role.to_sym, content: message.content) }
        response = llm.ask(question)
        answer = chat.messages.create!(role: "assistant", content: response.content.to_s)
        [answer, { input: response.tokens&.input, output: response.tokens&.output }]
      end

      def instructions(graph, context)
        <<~TEXT
          Tu es l'assistant de lecture de Roman 2.0 pour le livre « #{graph.book.title} ».
          Réponds en français, clairement, UNIQUEMENT à partir des sources ci-dessous :
          - [S…] extraits exacts du roman : priorité pour les détails précis (noms, montants, causes, dates) ;
          - [R] synopsis et [C…] résumés de chapitres : vue d'ensemble et ORDRE des événements (numéros de chapitre) ;
          - [M…] résumés d'épisodes (quelques pages) : enchaînement précis d'un épisode ;
          - [F…] faits, [T] chronologie d'une relation, [I] itinéraire : tirés du graphe de connaissances.
          Règles :
          - Respecte l'ordre du récit : un événement d'un chapitre antérieur vient avant.
          - Pour une question d'ensemble (parcours, étapes, évolution, dénouement), couvre TOUT le récit, du début à la fin.
          - Distingue ce que le texte affirme explicitement de ce qui relève de l'interprétation, et dis-le.
          - En cas de contradiction entre sources, préfère les extraits [S] et signale-la.
          - Cite tes sources entre crochets ([S2], [M14], [C12], [R], [F1], [T], [I]).
          - Si les sources ne permettent pas de répondre, dis-le honnêtement : n'invente rien.
          #{sections(context).join("\n\n")}
        TEXT
      end

      def sections(context)
        list = []
        list << "## Synopsis du roman [R]\n#{context.synopsis.context_text}" if context.synopsis
        if context.summaries.any?
          list << ("## Résumés de chapitres (ordre du récit)\n" +
                  context.summaries.map { |s|
                    "[C#{s.position}] Chapitre #{s.chapter.title}\n#{s.context_text}"
                  }.join("\n\n"))
        end
        if context.macro_summaries.any?
          list << "## Résumés d'épisodes (ordre du récit)\n" +
                  context.macro_summaries.map { |s| "[M#{s.chunk.position}] Chapitre #{s.chunk.chapter&.title}, p. #{s.chunk.page_start}-#{s.chunk.page_end}\n#{s.context_text}" }.join("\n\n")
        end
        if context.itinerary.any?
          list << ("## Itinéraire tiré du graphe [I] (ordre du récit)\n" +
                  context.itinerary.map { |s| "#{s.label} (ch. #{s.chapter})" }.join(" → "))
        end
        if context.timeline.any?
          list << ("## Chronologie de la relation [T] (ordre du récit)\n" +
                  context.timeline.map { |s|
                    "- ch. #{s.chapter} : #{s.label} « #{s.text.to_s.squish.truncate(220)} »"
                  }.join("\n"))
        end
        list << ("## Extraits du roman (ordre du récit)\n" +
                context.passages.each_with_index.map { |(chunk, _), i| passage_text(chunk, i) }.join("\n\n"))
        list << "## Faits du graphe de connaissances\n#{facts_text(context.facts)}"
        list
      end

      def passage_text(chunk, index)
        "[S#{index + 1}] (chapitre #{chunk.chapter&.title}, p. #{chunk.page_start}-#{chunk.page_end})\n#{chunk.content}"
      end

      def facts_text(facts)
        return "aucun fait pertinent" if facts.empty?

        facts.each_with_index.map do |r, i|
          "[F#{i + 1}] #{r.subject_entity.name} — #{r.predicate.label} → #{r.object_entity.name} " \
            "(confiance #{r.confidence_score.to_i}/100, #{r.assertion_type}) « #{r.relation_evidences.first&.quote} »"
        end.join("\n")
      end

      def save_sources(answer, graph, context, retrieval)
        rank = 0
        base = { intent: retrieval.analysis.intent, scope: retrieval.analysis.scope, profile: context.profile }
        context.passages.each_with_index do |(chunk, unit), i|
          MessageSource.create!(message: answer, graph_version: graph, source_type: "chunk", chunk: chunk, rank: rank += 1,
                                rrf_score: unit.rrf_score, rerank_score: unit.rerank_score, final_score: unit.final_score,
                                channels: base.merge(label: "S#{i + 1}", ranks: unit.channels, level: chunk.level,
                                                     active_channels: retrieval.active_channels, aliases: alias_trace(retrieval)))
        end
        [context.synopsis, *context.summaries, *context.macro_summaries].compact.each do |summary|
          label = { "book" => "R", "macro" => "M#{summary.chunk&.position}" }.fetch(summary.level, "C#{summary.position}")
          MessageSource.create!(message: answer, graph_version: graph, source_type: "summary", corpus_summary: summary,
                                rank: rank += 1, channels: base.merge(label: label))
        end
        context.facts.each_with_index do |relation, i|
          MessageSource.create!(message: answer, graph_version: graph, source_type: "relation", relation: relation,
                                rank: rank += 1, final_score: relation.confidence_score.to_f / 100,
                                channels: base.merge(label: "F#{i + 1}"))
        end
      end

      def alias_trace(retrieval)
        retrieval.entity_matches.map do |m|
          { alias: m.normalized_alias, entity_id: m.entity_id, candidates: m.candidate_entity_ids }
        end
      end

      # Entités déjà citées dans la conversation (désambiguïsation des alias).
      def previous_entities
        Relation.joins(:message_sources).where(message_sources: { chat_id: @chat.id })
                .pluck(:subject_entity_id, :object_entity_id).flatten.uniq
      end
    end
  end
end
