# Page Suivi (administrateur) : dates à l'heure de Paris, jours en français (l'application n'a pas de locale fr),
# liens d'exploration qui gardent la période choisie.
module MonitoringHelper
  DAY_NAMES = %w[dim. lun. mar. mer. jeu. ven. sam.].freeze
  LONG_DAY_NAMES = %w[dimanche lundi mardi mercredi jeudi vendredi samedi].freeze

  # Onglets de la vue d'ensemble et de la fiche d'un compte : [libellé, icône]
  OVERVIEW_TABS = {
    "dashboard" => ["Tableau de bord", "fa-gauge-high"],
    "accounts" => ["Comptes", "fa-users"],
    "activity" => ["Activité", "fa-calendar-days"],
    "questions" => ["Questions", "fa-circle-question"],
    "books" => ["Livres", "fa-book"],
    "explorer" => ["Explorer", "fa-diagram-project"]
  }.freeze
  USER_TABS = {
    "summary" => ["Synthèse", "fa-gauge-high"],
    "conversations" => ["Conversations", "fa-comments"],
    "timeline" => ["Chronologie", "fa-clock-rotate-left"]
  }.freeze

  # « sam. 12/12 »
  def monitoring_day(date) = "#{DAY_NAMES[date.wday]} #{date.strftime('%d/%m')}"

  # « samedi 12/12/2026 »
  def monitoring_long_day(date) = "#{LONG_DAY_NAMES[date.wday]} #{date.strftime('%d/%m/%Y')}"

  # Heure de Paris, format strftime (« 12/12 08:07 » par défaut) ; « Aucune » sans date
  def monitoring_time(time, format = "%d/%m %H:%M")
    time ? time.in_time_zone(Roman::UsageReport::TIME_ZONE).strftime(format) : "Aucune"
  end

  def monitoring_usd(amount) = number_to_currency(amount, unit: "$", precision: 2, format: "%n %u")

  # Vue d'ensemble : un onglet, avec ses filtres, en gardant la période
  def monitoring_overview_path(tab, **filters)
    monitoring_index_path({ tab: tab, period: @report&.period }.merge(filters).compact_blank)
  end

  # Fiche d'un compte : un onglet, avec ses filtres
  def monitoring_user_path(user, tab = nil, **filters)
    monitoring_path(user, { tab: tab }.merge(filters).compact_blank)
  end

  def monitoring_percent(value, total) = total.to_i.zero? ? 0 : (100.0 * value / total).round

  # Nom affiché d'un compte : prénom et nom, sinon l'adresse
  def monitoring_name(user) = user.full_name || user.email
end
