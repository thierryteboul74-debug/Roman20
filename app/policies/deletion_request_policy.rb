# Demandes de suppression de livres : la page Maintenance est réservée aux administrateurs.
# (Faire une demande se règle dans BookPolicy#request_deletion?.)
class DeletionRequestPolicy < ApplicationPolicy
  def index?
    user&.admin? || false
  end

  # Ouvrir une demande pour la traiter
  def show?
    user&.admin? || false
  end

  # Supprimer le livre demandé
  def approve?
    user&.admin? || false
  end

  # Refuser la demande
  def refuse?
    user&.admin? || false
  end
end
