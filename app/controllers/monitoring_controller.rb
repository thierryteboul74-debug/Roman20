# Suivi (administrateur) — activité des comptes depuis leur création, à partir des traces existantes
# (Roman::UsageReport, lecture seule). Onglets et filtres passent par l'URL : chaque vue a son lien.
#   GET /monitoring?tab=…&period=…      : tableau de bord, comptes, activité, questions, livres, Explorer
#   GET /monitoring/:id?tab=…           : fiche d'un compte (synthèse, conversations, chronologie)
class MonitoringController < ApplicationController
  TABS = %w[dashboard accounts activity questions books explorer].freeze
  USER_TABS = %w[summary conversations timeline].freeze

  before_action { authorize :monitoring, :index? } # toute la page : administrateurs (MonitoringPolicy)

  def index
    @report = Roman::UsageReport.new(period: params[:period])
    @tab = TABS.include?(params[:tab]) ? params[:tab] : "dashboard"
    @filter = Roman::UsageReport::ACCOUNT_FILTERS.key?(params[:filter]) ? params[:filter] : "all"
    @module_key = Roman::UsageReport::MODULES.key?(params[:module]) ? params[:module] : nil
    @book = Book.find_by(id: params[:book_id]) if params[:book_id].present?
    @day = parse_day(params[:day])
  end

  def show
    @user = User.find(params[:id])
    @sheet = Roman::UsageReport.user_sheet(@user)
    @tab = USER_TABS.include?(params[:tab]) ? params[:tab] : "summary"
    @module_key = Roman::UsageReport::Timeline::MODULE_FILTERS.key?(params[:module]) ? params[:module] : nil
    @book = Book.find_by(id: params[:book_id]) if params[:book_id].present?
    @chat = @user.chats.find_by(id: params[:chat_id]) if params[:chat_id].present?
    @day = parse_day(params[:day])
  end

  private

  def parse_day(value)
    Date.iso8601(value) if value.present?
  rescue Date::Error
    nil
  end
end
