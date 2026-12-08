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
  # Abandonner un import qui n'a pas abouti (PDF scanné, analyse interrompue) : l'administrateur, ou le lecteur
  # qui l'a importé tant que le livre n'est pas au Catalogue (état « processing », invisible des autres) et
  # qu'il est son seul lecteur. Le contrôleur vérifie en plus que l'analyse est bien arrêtée.
  def discard_import?
    return false unless user && record.importing?
    return true if user.admin?

    record.metadata.dig("import", "by_user_id") == user.id &&
      !record.users_books.where.not(user_id: user.id).exists?
  end

  def request_deletion?
    user.present? && !user.admin?
  end
  
end
