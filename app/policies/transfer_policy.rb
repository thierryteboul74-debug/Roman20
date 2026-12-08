# Transferts de livres traités entre bases (export, import) et volume de la base : administrateurs seulement.
# Politique sans modèle (TransfersController : authorize :transfer, :index? pour toutes ses actions).
class TransferPolicy < ApplicationPolicy
  def index?
    user&.admin? || false
  end
end
