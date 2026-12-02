# Chapitre d'une version de corpus (gelé avec elle).
class Chapter < ApplicationRecord
  include LockedWithParentVersion

  locked_by :corpus_version

  belongs_to :corpus_version
  has_many :chunks

  # Section placée AVANT le premier chapitre (page de titre, table des matières), nommée ainsi par
  # lib/roman_pipeline/structure_parser.rb. La table des matières résume toute l'intrigue : elle est
  # exclue du mode marque-page (anti-spoiler).
  PREAMBLE_TITLE = "Début de l'œuvre".freeze

  def preamble? = title == PREAMBLE_TITLE
end
