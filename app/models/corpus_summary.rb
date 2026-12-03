# Résumé d'une version de corpus scellée (étape 4.5) : 'chapter' (un par chapitre), 'macro' (un par chunk
# macro, épisode de quelques pages) ou 'book' (synopsis).
# Insertion seule (trigger) : un résumé n'est jamais modifié ; un nouveau prompt crée de nouvelles lignes.
class CorpusSummary < ApplicationRecord
  LEVELS = %w[chapter macro book].freeze

  belongs_to :corpus_version
  belongs_to :pipeline_run
  belongs_to :chapter, optional: true
  belongs_to :chunk, optional: true
  belongs_to :llm_call, optional: true

  has_neighbors :embedding

  scope :chapters, -> { where(level: "chapter").order(:position) }
  scope :macros,   -> { where(level: "macro") }
  scope :book,     -> { where(level: "book") }
  scope :for_prompt, ->(sha) { where(prompt_sha256: sha) }

  validates :level, inclusion: { in: LEVELS }

  def readonly? = persisted?

  # Texte injecté dans le contexte du chatbot (résumé + repères structurés).
  def context_text
    data = structured || {}
    lines = [content]
    lines << "Lieux : #{data['places_in_order'].join(' → ')}" if data["places_in_order"].present?
    lines << "Déplacements : #{data['transports'].join(' ; ')}" if data["transports"].present?
    lines << "Repères de temps : #{data['time_markers'].join(' ; ')}" if data["time_markers"].present?
    # L'itinéraire généré pour le livre n'est PAS injecté : moins fiable (étape 4.5) que les lignes
    # « Lieux / Déplacements » de chaque résumé de chapitre, qui donnent déjà l'ordre du récit.
    if data["characters"].is_a?(Array)
      data["characters"].each do |c|
        lines << "#{c['name']} : #{c['role']} — #{c['evolution']}" if c.is_a?(Hash)
      end
    end
    lines << "Thèmes : #{data['themes'].join(' ; ')}" if data["themes"].present?
    lines.join("\n")
  end
end
