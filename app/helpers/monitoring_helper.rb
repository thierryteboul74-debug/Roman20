# Page Suivi (administrateur) : dates à l'heure de Paris, jours en français (l'application n'a pas de locale fr).
module MonitoringHelper
  DAY_NAMES = %w[dim. lun. mar. mer. jeu. ven. sam.].freeze
  LONG_DAY_NAMES = %w[dimanche lundi mardi mercredi jeudi vendredi samedi].freeze

  # « sam. 12/12 »
  def monitoring_day(date) = "#{DAY_NAMES[date.wday]} #{date.strftime('%d/%m')}"

  # « samedi 12/12/2026 »
  def monitoring_long_day(date) = "#{LONG_DAY_NAMES[date.wday]} #{date.strftime('%d/%m/%Y')}"

  # Heure de Paris, format strftime (« 12/12 08:07 » par défaut) ; « Aucune » sans date
  def monitoring_time(time, format = "%d/%m %H:%M")
    time ? time.in_time_zone(Roman::UsageReport::TIME_ZONE).strftime(format) : "Aucune"
  end

  def monitoring_usd(amount) = number_to_currency(amount, unit: "$", precision: 2, format: "%n %u")
end
