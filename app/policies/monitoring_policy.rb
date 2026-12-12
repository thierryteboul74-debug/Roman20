# Suivi de l'activité des comptes (page Suivi) : administrateurs seulement.
# Politique sans modèle (MonitoringController : authorize :monitoring, :index? pour toutes ses actions).
class MonitoringPolicy < ApplicationPolicy
  def index?
    user&.admin? || false
  end
end
