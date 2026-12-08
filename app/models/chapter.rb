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

  # Paratexte d'édition reconnu à son titre (table des matières, « À propos de cette édition électronique »,
  # « Copyright », guide de lecture…) : jamais présenté au lecteur comme un chapitre du récit. Depuis
  # section-boundaries/8, le découpage ne l'indexe plus (ni chunks, ni graphe, ni résumé) ; une version de corpus
  # découpée avant le garde indexé jusqu'à son retraitement.
  def paratext? = leaf? && RomanPipeline::StructureParser.edition_matter_title?(title)

  # Hors du récit : préambule ou paratexte d'édition (frise, marque-page, résumé de l'histoire, Narrative Backbone).
  def outside_story? = preamble? || paratext?

  # Sections du récit (parties comprises), dans l'ordre du livre : ni préambule ni paratexte d'édition.
  # Le paratexte se reconnaît à son titre (expression Ruby) : les sections d'une version sont lues, puis écartées.
  def self.in_story
    outside = select(:id, :title, :kind).to_a.select(&:outside_story?).map(&:id)
    where.not(id: outside).order(:position)
  end
end
