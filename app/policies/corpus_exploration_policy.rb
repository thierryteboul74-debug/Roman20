# Roman 2.0 : pages de lecture du corpus d'un livre et API JSON du graphe.
#  - show?    : réservé aux administrateurs (chapitres et résumés, liens d'administration).
#  - explore? : l'Explorer de l'univers (graphe, fiches d'entités, carte du lecteur, citations, passages et
#               résumés du tiroir des sources). Ouvert à tous les lecteurs pour un livre dont le graphe actif est
#               finalisé ; un administrateur peut aussi explorer un graphe en cours de construction.
#               record : le livre.
class CorpusExplorationPolicy < ApplicationPolicy
  def show?
    user&.admin? || false
  end

  def explore?
    return false unless user
    return true if user.admin?

    record.is_a?(Book) && record.active_graph_version&.status == "finalized"
  end
end
