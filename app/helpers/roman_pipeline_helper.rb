# Roman 2.0 : affichage des écrans de contrôle du pipeline (badges de statut, nombres, montants).
# Le style vient de app/assets/stylesheets/roman_design.scss (système de design Roman 2.0, classes `rds-*`).
module RomanPipelineHelper
  STATUS_LABELS = {
    done: "Terminé", running: "En cours", partial: "Inachevé", pending: "À venir", failed: "Échec"
  }.freeze

  # Statut brut d'un enregistrement (corpus, run, graphe, appel) -> famille de couleur du design.
  RAW_STATUS = {
    "sealed" => :done, "succeeded" => :done, "finalized" => :done, "active" => :done,
    "failed" => :failed, "cancelled" => :failed, "discarded" => :failed,
    "importing" => :running, "chunking" => :running, "embedding" => :running, "running" => :running,
    "building" => :running, "consolidating" => :running, "in_flight" => :running,
    "paused" => :partial, "candidate" => :partial
  }.freeze

  # Charge la feuille du système de design (une fois par page) : à appeler en tête de chaque vue du pipeline.
  def roman_design_assets
    return if @roman_design_loaded

    @roman_design_loaded = true
    content_for :head, stylesheet_link_tag("roman_design", "data-turbo-track": "reload")
  end

  def roman_status_badge(status)
    status = status.to_sym
    tag.span(STATUS_LABELS.fetch(status, status.to_s), class: "rds-status rds-status--#{status}")
  end

  def roman_raw_badge(value)
    tag.span(value, class: "rds-status rds-status--#{RAW_STATUS.fetch(value.to_s, :pending)}")
  end

  # Frise compacte des étapes d'un corpus (une pastille par étape, libellé au survol).
  def roman_steps_strip(steps)
    tag.span(class: "rds-steps") do
      safe_join(steps.map { |step| tag.span(class: step.status, title: "#{step.label} : #{step.summary}") })
    end
  end

  # Page Pipeline (pipelines/index), dans le style de l'application (components/_pipeline.scss) :
  # pastille de statut et frise des étapes, sans la feuille roman_design.
  def pipeline_status(status, label = nil)
    tag.span(label || STATUS_LABELS.fetch(status.to_sym, status.to_s), class: "pipeline-status pipeline-status--#{status}")
  end

  # Alerte de qualité du découpage structurel (rien si la structure est fiable). Le premier motif au survol.
  STRUCTURE_LEVEL_STATUS = { warning: :partial, poor: :failed }.freeze

  def pipeline_structure_alert(audit)
    return if audit.nil? || audit.good? || audit.leaf_count.zero?

    tag.span(RomanPipeline::StructureAudit::LEVEL_LABELS.fetch(audit.level),
             class: "pipeline-status pipeline-status--#{STRUCTURE_LEVEL_STATUS.fetch(audit.level)}",
             title: audit.anomalies.first&.message)
  end

  def roman_structure_badge(audit)
    status = audit.good? ? :done : STRUCTURE_LEVEL_STATUS.fetch(audit.level)
    tag.span("#{RomanPipeline::StructureAudit::LEVEL_LABELS.fetch(audit.level)} · #{audit.score}/100",
             class: "rds-status rds-status--#{status}")
  end

  # Volume lisible (page Transferts) : « 590 Mo », « 1,02 Go » (l'application n'a pas de locale française).
  BYTE_UNITS = { "Byte" => "o", "Bytes" => "o", "KB" => "Ko", "MB" => "Mo", "GB" => "Go", "TB" => "To" }.freeze

  def roman_bytes(bytes)
    number_to_human_size(bytes, precision: 3, separator: ",", delimiter: " ")
      .sub(/[A-Za-z]+\z/) { |unit| BYTE_UNITS.fetch(unit, unit) }
  end

  def pipeline_steps(steps)
    tag.span(class: "pipeline-steps", role: "img",
             aria: { label: steps.map { |step| "#{step.label} : #{STATUS_LABELS.fetch(step.status.to_sym, step.status)}" }.join(", ") }) do
      safe_join(steps.map { |step| tag.span(class: "pipeline-steps__dot #{step.status}", title: "#{step.label} : #{step.summary}") })
    end
  end

  ENTITY_TYPES = {
    "character" => "Personnages", "location" => "Lieux", "object" => "Objets",
    "organization" => "Organisations", "other" => "Autres"
  }.freeze

  def roman_entity_type(type) = ENTITY_TYPES.fetch(type.to_s, type.to_s)

  # Durée lisible : « 45 s », « 12 min », « 1 h 05 ».
  def roman_duration(seconds)
    seconds = seconds.to_i
    return "#{seconds} s" if seconds < 60
    return "#{(seconds / 60.0).round} min" if seconds < 3600

    format("%d h %02d", seconds / 3600, (seconds % 3600) / 60)
  end

  # « il y a 4 s », « il y a 3 min »…
  def roman_ago(time) = "il y a #{roman_duration((Time.current - time).to_i.clamp(0, 10.years.to_i))}"

  def roman_number(value) = number_with_delimiter(value.to_i, delimiter: " ")
  def roman_usd(value, digits = 4) = "#{value.to_f.round(digits)} $"
end
