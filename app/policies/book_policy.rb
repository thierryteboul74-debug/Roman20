# Livres du Catalogue.
# Supprimer définitivement un livre (Catalogue + base, pour tous les lecteurs) est réservé aux administrateurs.
class BookPolicy < ApplicationPolicy
  def destroy?
    user&.admin? || false
  end
end
