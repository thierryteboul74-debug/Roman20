# Roman 2.0 : la page Sandpit (banc de test provisoire) est réservée aux administrateurs.
class SandpitPolicy < ApplicationPolicy
  def show?
    user.admin?
  end
end
