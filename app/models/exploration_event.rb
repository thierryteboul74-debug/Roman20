# Geste d'exploration d'un lecteur dans le graphe (étape 5.3) : fiche ouverte, voisins développés,
# lien ou passage ouvert, chapitres regardés, question posée. Insertion seule (trigger en base).
# Strictement personnel : toujours lu à travers l'utilisateur connecté.
class ExplorationEvent < ApplicationRecord
  KINDS = %w[entity_opened entity_expanded relation_opened passage_opened chapters_viewed question_asked].freeze
  CLIENT_KINDS = (KINDS - %w[question_asked]).freeze # question_asked est écrit par le serveur (ask)

  belongs_to :user
  belongs_to :book
  belongs_to :graph_version
  belongs_to :chat, optional: true
  belongs_to :message, optional: true
  belongs_to :entity, optional: true
  belongs_to :relation, optional: true
  belongs_to :chunk, optional: true

  validates :kind, inclusion: { in: KINDS }

  before_validation { self.stable_key ||= entity && self.class.stable_key(entity) }

  # Clé lisible d'une entité, indépendante du graphe : « character:phileas fogg ».
  def self.stable_key(entity) = "#{entity.entity_type}:#{entity.normalized_name}"

  def readonly? = persisted? # insertion seule, comme en base
end
