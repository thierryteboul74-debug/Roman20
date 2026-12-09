# Un événement du récit dans le Narrative Backbone (WI-1b, docs/NARRATIVE_BACKBONE_PHASE0.md § 4.1), construit par
# Roman::Narrative::EventRegistry à partir des résumés (candidats) puis vérifié sur le texte (preuves).
#  narrative_order : rang dans l'ordre du récit ; story_order : rang dans la chronologie de l'histoire (une analepse
#                    est racontée après des événements qu'elle précède).
#  validation_status : proposed (aucune citation trouvée), verified (au moins une citation le confirme),
#                      rejected (contredit par le texte, jamais présenté), human_validated.
#  sources : origine (résumés, passe, version d'avant correction, noms non résolus dans le graphe).
# Gelé avec son backbone (LockedWithParentVersion + trigger roman_guard_narrative_child).
class NarrativeEvent < ApplicationRecord
  include LockedWithParentVersion

  locked_by :narrative_backbone

  TYPES = %w[decision encounter revelation conflict journey obstacle action state resolution].freeze
  STATUSES = %w[proposed verified rejected human_validated].freeze

  belongs_to :narrative_backbone
  belongs_to :corpus_version
  belongs_to :chapter
  belongs_to :episode_chunk, class_name: "Chunk", optional: true
  has_many :narrative_participants
  has_many :narrative_evidences
  has_many :narrative_branch_points

  scope :story_ordered, -> { order(:story_order) }
  scope :narrative_ordered, -> { order(:narrative_order) }
  # Ce qui peut être présenté comme un fait du roman (CANON) : confirmé par une citation ou validé par un humain.
  scope :canon, -> { where(validation_status: %w[verified human_validated]) }

  validates :event_type, inclusion: { in: TYPES }
  validates :validation_status, inclusion: { in: STATUSES }

  # Raconté plus tard qu'il n'a eu lieu (analepse) ?
  def flashback?
    sources["flashback"].present?
  end
end
