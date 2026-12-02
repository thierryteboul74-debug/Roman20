# Personnage, lieu, organisation ou objet d'une version de graphe.
# À la création, son nom normalisé est automatiquement enregistré comme alias (exigé à la finalisation).
class Entity < ApplicationRecord
  include LockedWithParentVersion

  locked_by :graph_version

  TYPES = %w[character location organization object other].freeze

  belongs_to :graph_version
  has_many :entity_aliases, dependent: :destroy
  has_many :entity_mentions, dependent: :destroy
  has_many :subject_relations, class_name: "Relation", foreign_key: :subject_entity_id, dependent: :destroy
  has_many :object_relations, class_name: "Relation", foreign_key: :object_entity_id, dependent: :destroy

  validates :entity_type, inclusion: { in: TYPES }

  before_validation { self.normalized_name = Roman::TextNormalizer.normalize(name) if normalized_name.blank? }
  after_create :create_name_alias

  private

  def create_name_alias
    entity_aliases.create!(graph_version: graph_version, normalized_alias: normalized_name,
                           display_alias: name, origin: "name")
  end
end
