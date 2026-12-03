# Fait consolidé du graphe. confidence_score est calculé par PostgreSQL :
# 0,40 E + 0,25 P + 0,20 C + 0,15 X (indicateur heuristique sur 100, pas une probabilité).
class Relation < ApplicationRecord
  include LockedWithParentVersion

  locked_by :graph_version

  ASSERTION_TYPES = %w[explicit inferred interpreted].freeze

  belongs_to :graph_version
  belongs_to :subject_entity, class_name: "Entity"
  belongs_to :object_entity, class_name: "Entity"
  belongs_to :predicate
  has_many :relation_evidences, dependent: :destroy
  has_many :message_sources, dependent: :restrict_with_error

  validates :assertion_type, inclusion: { in: ASSERTION_TYPES }
end
