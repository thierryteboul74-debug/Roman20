# Roman 2.0 : calcule la réponse à la question en attente d'une conversation RAG (5 à 15 s, appel payant plafonné
# par le budget IA). Jamais relancé automatiquement : en cas d'échec, c'est le lecteur qui repose sa question.
class RagAnswerJob < ApplicationJob
  queue_as :default

  def perform(chat, pending_id)
    pending = chat.pending_question
    return unless pending && pending["id"] == pending_id

    question = pending["question"]
    answerer = Roman::Rag::Answerer.new(chat)
    answer = answerer.call(question, fresh: pending["fresh"])
    Roman::Rag::QuestionJournal.record(question, answer, answerer)
    chat.finish_question!(pending_id)
  rescue AiBudget::Exceeded
    chat.finish_question!(pending_id, error: "Le budget IA est atteint : aucune nouvelle réponse ne peut être calculée.")
  rescue Roman::Rag::Answerer::NoActiveGraph
    chat.finish_question!(pending_id, error: "Ce livre n'a plus de graphe actif.")
  rescue StandardError => e
    Rails.logger.error("[RagAnswerJob] chat #{chat.id} : #{e.class} #{e.message}")
    chat.finish_question!(pending_id, error: "La réponse n'a pas pu être calculée. Réessayez dans un instant.")
  end
end
