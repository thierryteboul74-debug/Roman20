# Un Knowledge Graph construit par UN run 'graph_build' sur UNE version de corpus scellée.
#  status           : building -> consolidating -> finalized (ou failed / discarded)
#  activation_state : candidate -> active -> archived (-> active)   [P1]
# Une fois finalisé, son contenu est gelé ; seule l'activation peut encore changer.
class GraphVersion < ApplicationRecord
  STATUSES = %w[building consolidating finalized failed discarded].freeze
  OPEN_STATUSES = %w[building consolidating].freeze
  ACTIVATION_STATES = %w[candidate active archived].freeze

  belongs_to :book
  belongs_to :corpus_version
  belongs_to :pipeline_run
  has_many :chunk_extractions
  has_many :entities
  has_many :entity_aliases
  has_many :relations
  has_many :narrative_backbones

  scope :finalized,  -> { where(status: "finalized") }
  scope :active,     -> { where(activation_state: "active") }
  scope :candidates, -> { finalized.where(activation_state: "candidate") }
  scope :archived,   -> { where(activation_state: "archived") }

  validates :status, inclusion: { in: STATUSES }
  validates :activation_state, inclusion: { in: ACTIVATION_STATES }

  # Crée le run 'graph_build' puis la version de graphe, dans une transaction.
  def self.start_build!(corpus_version:, prompt_sha256:, chunks_expected:)
    extraction = RomanAi.config.kg_extraction
    transaction do
      run = PipelineRun.create!(book: corpus_version.book, corpus_version: corpus_version, kind: "graph_build",
                                generation_model: extraction.model, prompt_version: extraction.prompt_version,
                                prompt_sha256: prompt_sha256, chunks_expected: chunks_expected,
                                ai_config: RomanAi.snapshot, started_at: Time.current)
      create!(book: corpus_version.book, corpus_version: corpus_version, pipeline_run: run,
              extraction_model: extraction.model, prompt_version: extraction.prompt_version,
              prompt_sha256: prompt_sha256)
    end
  end

  def locked?
    !OPEN_STATUSES.include?(status_in_database)
  end

  def start_consolidation!
    update!(status: "consolidating", consolidation_model: RomanAi.config.kg_consolidation.strategy)
  end

  # K2 : transaction dédiée. On verrouille d'abord la ligne (FOR UPDATE), ce qui attend la fin des
  # écritures en cours ; les contrôles de finalisation sont faits par PostgreSQL (trigger).
  def finalize!
    transaction do
      self.class.connection.execute(
        "SET LOCAL lock_timeout = #{self.class.connection.quote(RomanAi.config.finalization.lock_timeout)}"
      )
      lock!
      next if status == "finalized" # finalisation concurrente déjà faite : rien à refaire

      update!(status: "finalized")
      pipeline_run.succeed!
    end
  rescue StandardError
    restore_attributes # l'objet Ruby reflète à nouveau l'état réel en base
    raise
  end

  def fail!(message)
    transaction do
      update!(status: "failed", error_message: message)
      pipeline_run.fail!(message) if pipeline_run.open?
    end
  end

  # Abandon VOLONTAIRE d'un graphe en construction (ex. changement de modèle) : rien n'est supprimé,
  # les traces (llm_calls, dépenses) sont conservées ; son run est annulé pour libérer la place.
  def discard!(reason)
    transaction do
      update!(status: "discarded", error_message: reason)
      pipeline_run.cancel!(reason) if pipeline_run.open?
    end
  end

  # Met ce graphe en service pour son livre ; l'éventuel graphe actif précédent est archivé.
  def activate!
    transaction do
      self.class.active.where(book_id: book_id).where.not(id: id).find_each(&:archive!)
      update!(activation_state: "active", activated_at: Time.current)
    end
  end

  def archive!
    update!(activation_state: "archived", deactivated_at: Time.current)
  end
end
