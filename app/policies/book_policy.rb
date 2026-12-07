# Livres du Catalogue.
# Supprimer définitivement un livre (Catalogue + base, pour tous les lecteurs) est réservé aux administrateurs.
class BookPolicy < ApplicationPolicy
  def update_cover?
    user.present?
  end

  def update?
    user&.admin? || false
  end

  def destroy?
    user&.admin? || false
  end

  # Demander la suppression d'un livre : tout lecteur connecté. Un administrateur, lui, supprime directement.
  def request_deletion?
    user.present? && !user.admin?
  end
  
end
