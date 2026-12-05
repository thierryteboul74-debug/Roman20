# Roman 2.0 : pages de lecture du corpus d'un livre (graphe, carte d'exploration, fiches d'entités, chapitres et
# résumés, tiroir des sources) et API JSON du graphe. Réservées aux administrateurs, comme l'était le Sandpit.
class CorpusExplorationPolicy < ApplicationPolicy
  def show?
    user&.admin? || false
  end
end
