# Chapitre ou partie d'une version de corpus (gelé avec elle).
class Chapter < ApplicationRecord
  include LockedWithParentVersion

  locked_by :corpus_version

  KINDS = %w[chapter part].freeze

  belongs_to :corpus_version
  belongs_to :parent, class_name: "Chapter", optional: true
  has_many :children, -> { order(:position) }, class_name: "Chapter", foreign_key: :parent_id, inverse_of: :parent
  has_many :chunks

  scope :parts, -> { where(kind: "part") }
  scope :leaves, -> { where(kind: "chapter") }

  validates :kind, inclusion: { in: KINDS }

  # Section placée AVANT le premier chapitre (page de titre, table des matières), nommée ainsi par
  # lib/roman_pipeline/structure_parser.rb. La table des matières résume toute l'intrigue : elle est
  # exclue du mode marque-page (anti-spoiler).
  PREAMBLE_TITLE = "Début de l'œuvre".freeze

  def preamble? = title == PREAMBLE_TITLE
  def part? = kind == "part"
  def leaf? = kind == "chapter"
end
