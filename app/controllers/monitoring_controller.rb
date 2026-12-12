# Suivi (administrateur) — activité des comptes depuis leur création, à partir des traces existantes
# (Roman::UsageReport, lecture seule). GET /monitoring : vue d'ensemble ; GET /monitoring/:id : fiche d'un compte.
class MonitoringController < ApplicationController
  before_action { authorize :monitoring, :index? } # toute la page : administrateurs (MonitoringPolicy)

  def index
    @report = Roman::UsageReport.new(period: params[:period])
  end

  def show
    @user = User.find(params[:id])
    @sheet = Roman::UsageReport.user_sheet(@user)
  end
end
