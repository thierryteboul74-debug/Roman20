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

  ENTITY_TYPES = {
    "character" => "Personnages", "location" => "Lieux", "object" => "Objets",
    "organization" => "Organisations", "other" => "Autres"
  }.freeze

  def roman_entity_type(type) = ENTITY_TYPES.fetch(type.to_s, type.to_s)

  def roman_number(value) = number_with_delimiter(value.to_i, delimiter: " ")
  def roman_usd(value, digits = 4) = "#{value.to_f.round(digits)} $"
end
