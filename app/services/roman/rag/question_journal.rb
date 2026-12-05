# Journal d'exploration : la question posée et les entités / relations mobilisées par la réponse.
# Un échec est seulement journalisé : il ne doit pas faire perdre une réponse déjà payée.
module Roman
  module Rag
    module QuestionJournal
      module_function

      def record(question, answer, answerer)
        chat = answer.chat
        payload = answerer.last_payload || {}
        facts = Array(payload["facts"])
        entity_ids = (Array(payload["entities"]).pluck("entity_id") + facts.pluck("subject_id") +
                      facts.pluck("object_id")).compact.uniq
        ExplorationEvent.create!(user: chat.user, book: chat.book, graph_version: chat.book.active_graph_version,
                                 chat: chat, message: answer, kind: "question_asked",
                                 payload: { question: question, entity_ids: entity_ids,
                                            relation_ids: facts.pluck("relation_id").compact,
                                            cached: answerer.last_hit.present? })
      rescue StandardError => e
        Rails.logger.warn("[exploration] question non journalisée : #{e.class} #{e.message}")
      end
    end
  end
end
