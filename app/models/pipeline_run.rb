# Une exécution du pipeline : 'ingestion' (produit une version de corpus), 'graph_build' (version de graphe),
# 'summarization' (résumés) ou 'narrative_build' (backbone narratif). Statuts : running, paused, succeeded,
# failed, cancelled.
# Un run terminé est figé (trigger) ; il n'y a pas de failed_at : finished_at + statut suffisent.
class PipelineRun < ApplicationRecord
  KINDS = %w[ingestion graph_build summarization narrative_build].freeze
  STATUSES = %w[running paused succeeded failed cancelled].freeze
  OPEN_STATUSES = %w[running paused].freeze

  belongs_to :book
  belongs_to :corpus_version
  has_many :llm_calls
  has_one :graph_version

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }

  def open?
    OPEN_STATUSES.include?(status_in_database)
  end

  def readonly?
    super || (persisted? && !open?)
  end

  # reason : budget, manual ou error (contrainte en base) ; message : la cause, pour l'écran de suivi.
  def pause!(reason, message = nil)
    update!(status: "paused", pause_reason: reason, paused_at: Time.current, error_message: message)
  end

  def resume!
    update!(status: "running", pause_reason: nil, paused_at: nil, error_message: nil)
  end

  def succeed!
    update!(status: "succeeded", finished_at: Time.current)
  end

  def fail!(message)
    update!(status: "failed", error_message: message, finished_at: Time.current, paused_at: nil, pause_reason: nil)
  end

  def cancel!(message)
    update!(status: "cancelled", error_message: message, finished_at: Time.current, paused_at: nil, pause_reason: nil)
  end
end
