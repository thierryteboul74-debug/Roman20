# Passage de texte : macro ▸ méso ▸ micro. Seuls les micro-chunks portent un embedding.
# search_vector (recherche plein texte) est calculé par PostgreSQL.
class Chunk < ApplicationRecord
  include LockedWithParentVersion

  locked_by :corpus_version

  LEVELS = %w[macro meso micro].freeze

  belongs_to :corpus_version
  belongs_to :chapter, optional: true
  belongs_to :parent, class_name: "Chunk", optional: true
  has_many :children, class_name: "Chunk", foreign_key: :parent_id
  has_many :chunk_extractions

  has_neighbors :embedding, dimensions: RomanAi.config.embeddings.dimensions

  scope :macro, -> { where(level: "macro") }
  scope :meso,  -> { where(level: "meso") }
  scope :micro, -> { where(level: "micro") }

  # Recherche plein texte française sans accents (« reforme » trouve « Réforme »).
  scope :matching_text, lambda { |query|
    where("search_vector @@ websearch_to_tsquery('public.french_unaccent', ?)", query)
  }

  before_validation :copy_parent_level
  before_save :copy_parent_level

  validates :level, inclusion: { in: LEVELS }

  private

  def copy_parent_level
    self.parent_level = parent&.level
  end
end
