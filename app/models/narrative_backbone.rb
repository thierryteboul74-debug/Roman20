# Une version du Narrative Backbone d'un livre (docs/NARRATIVE_BACKBONE_PHASE0.md), construite par UN run
# 'narrative_build' à partir d'UN graphe finalisé. Même cycle de vie que GraphVersion :
#  status           : building -> consolidating -> finalized (ou failed / discarded)
#  activation_state : candidate -> active -> archived (-> active) ; un seul backbone actif par livre
# Une fois finalisé, son contenu est gelé (triggers PostgreSQL + LockedWithParentVersion des tables filles).
# Couches livrées : fiches personnages (WI-1a), registre des événements (WI-1b), embranchements du What If
# (branches). Liens causaux, arcs et états suivront.
class NarrativeBackbone < ApplicationRecord
  STATUSES = %w[building consolidating finalized failed discarded].freeze
  OPEN_STATUSES = %w[building consolidating].freeze
  ACTIVATION_STATES = %w[candidate active archived].freeze

  belongs_to :book
  belongs_to :corpus_version
  belongs_to :graph_version
  belongs_to :pipeline_run
  has_many :character_profiles
  has_many :narrative_events
  has_many :narrative_participants
  has_many :narrative_evidences
  has_many :narrative_branch_points

  scope :finalized, -> { where(status: "finalized") }
  scope :active,    -> { where(activation_state: "active") }

  validates :status, inclusion: { in: STATUSES }
  validates :activation_state, inclusion: { in: ACTIVATION_STATES }

  # Crée le run 'narrative_build' puis le backbone, dans une transaction. version : suivante pour ce livre.
  def self.start_build!(graph_version:, prompt_sha256:, items_expected:)
    settings = RomanAi.config.narrative
    transaction do
      run = PipelineRun.create!(book: graph_version.book, corpus_version: graph_version.corpus_version,
                                kind: "narrative_build", generation_model: settings.model,
                                prompt_version: settings.prompt_version, prompt_sha256: prompt_sha256,
                                chunks_expected: items_expected, ai_config: RomanAi.snapshot, started_at: Time.current)
      create!(book: graph_version.book, corpus_version: graph_version.corpus_version, graph_version: graph_version,
              pipeline_run: run, version: where(book_id: graph_version.book_id).maximum(:version).to_i + 1,
              model: settings.model, prompt_version: settings.prompt_version, prompt_sha256: prompt_sha256)
    end
  end

  def locked?
    !OPEN_STATUSES.include?(status_in_database)
  end

  def start_consolidation!
    update!(status: "consolidating")
  end

  # Gèle le backbone et clôt son run ; stats : bilan des étapes (fiches créées, rejetées…).
  def finalize!(stats = {})
    transaction do
      lock!
      next if status == "finalized"

      update!(status: "finalized", stats: self.stats.merge(stats.deep_stringify_keys))
      pipeline_run.succeed!
    end
  end

  def fail!(message)
    transaction do
      update!(status: "failed", error_message: message)
      pipeline_run.fail!(message) if pipeline_run.open?
    end
  end

  # Abandon VOLONTAIRE d'un backbone en construction (prompt ou résumés changés) : rien n'est supprimé, les traces
  # (llm_calls, dépenses) sont conservées ; son run est annulé pour libérer la place.
  def discard!(reason)
    transaction do
      update!(status: "discarded", error_message: reason)
      pipeline_run.cancel!(reason) if pipeline_run.open?
    end
  end

  # Met ce backbone en service pour son livre ; l'éventuel backbone actif précédent est archivé.
  def activate!
    transaction do
      self.class.active.where(book_id: book_id).where.not(id: id).find_each(&:archive!)
      update!(activation_state: "active", activated_at: Time.current)
    end
  end

  def archive!
    update!(activation_state: "archived", deactivated_at: Time.current)
  end

  # Mise en service AUTOMATIQUE (fin de construction, import) : seulement si ce backbone est finalisé, que son graphe
  # est le graphe actif du livre, et que le backbone actif porte sur un autre graphe ou est plus ancien.
  # Retourne true si ce backbone est en service.
  def promote!
    return true if activation_state == "active"
    return false unless status == "finalized" && graph_version.reload.activation_state == "active"

    current = self.class.active.find_by(book_id: book_id)
    activate! if current.nil? || current.graph_version_id != graph_version_id || current.version < version
    activation_state == "active"
  end
end
