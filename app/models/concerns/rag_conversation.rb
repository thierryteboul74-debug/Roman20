# Roman 2.0 : conversation du chat RAG (mode « rag »). L'Answerer n'enregistre la question qu'au moment de
# générer la réponse : en attendant, elle est conservée dans chats.setup["pending"], puis effacée ; en cas
# d'échec, setup["failed"] garde la question et le message à afficher.
module RagConversation
  extend ActiveSupport::Concern

  # Au-delà, le traitement est considéré comme interrompu (ex. serveur redémarré) : la saisie est rendue.
  PENDING_TIMEOUT = 3.minutes
  INTERRUPTED = "La réponse a été interrompue. Vous pouvez reposer la question.".freeze

  included do
    scope :rag, -> { where(mode: "rag") }
  end

  # Enregistre la question et lance le calcul. Retourne false si une réponse est déjà en cours
  # (double envoi) : chaque calcul est payant.
  def ask_later(question, fresh: false)
    id = SecureRandom.uuid
    started = with_lock do
      next false if pending_question

      update!(setup: setup.except("failed").merge(
        "pending" => { "id" => id, "question" => question, "fresh" => fresh, "at" => Time.current.iso8601 }
      ))
    end
    RagAnswerJob.perform_later(self, id) if started
    started
  end

  # Question en cours de traitement ({ "id", "question", "fresh", "at" }), ou nil.
  def pending_question
    pending = setup["pending"]
    pending if pending && Time.zone.parse(pending["at"]) > PENDING_TIMEOUT.ago
  end

  # Dernière question restée sans réponse ({ "question", "fresh", "message" }), ou nil.
  def failed_question
    return setup["failed"] if setup["pending"].blank?

    setup["pending"].merge("message" => INTERRUPTED) unless pending_question
  end

  # Fin du traitement `id` (ignorée si une autre question a été posée entre-temps).
  def finish_question!(id, error: nil)
    with_lock do
      pending = setup["pending"]
      next unless pending && pending["id"] == id

      failed = error ? { "failed" => pending.slice("question", "fresh").merge("message" => error) } : {}
      update!(setup: setup.except("pending").merge(failed))
    end
  end
end
