# Fiche d'un personnage (3 à 4 lignes), rédigée UNIQUEMENT à partir des données du pipeline (résumés du livre,
# relations du graphe) par Roman::Narrative::ProfileWriter. Affichée dans la fiche entité de l'Explorer.
#  spoiler_chapter : position du dernier chapitre dont la fiche utilise le contenu (anti-spoiler du marque-page)
#  sources         : ce qui a été transmis au modèle (chapitres des extraits, relations), pour la traçabilité
# Gelée avec son backbone (LockedWithParentVersion + trigger roman_guard_narrative_child).
class CharacterProfile < ApplicationRecord
  include LockedWithParentVersion

  locked_by :narrative_backbone

  belongs_to :narrative_backbone
  belongs_to :graph_version
  belongs_to :entity
  belongs_to :llm_call, optional: true

  # Fiche du personnage dans le backbone ACTIF bâti sur ce graphe, s'il y en a une.
  def self.active_for(graph, entity_id)
    joins(:narrative_backbone)
      .where(narrative_backbones: { graph_version_id: graph.id, activation_state: "active" }, entity_id: entity_id)
      .first
  end

  # Lisible avec ce marque-page (nil = livre entier) ?
  def readable_until?(reading_limit)
    reading_limit.nil? || spoiler_chapter.nil? || spoiler_chapter <= reading_limit
  end
end
