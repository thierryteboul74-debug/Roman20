# Une entité du graphe du backbone impliquée dans un événement narratif, avec son rôle. Gelée avec son backbone.
class NarrativeParticipant < ApplicationRecord
  include LockedWithParentVersion

  locked_by :narrative_backbone

  ROLES = %w[agent patient witness location object].freeze

  belongs_to :narrative_backbone
  belongs_to :narrative_event
  belongs_to :graph_version
  belongs_to :entity

  validates :role, inclusion: { in: ROLES }
end
