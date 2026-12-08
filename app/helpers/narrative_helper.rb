# Roman 2.0 : libellés de l'inspection du Narrative Backbone (backbones/show, administrateurs).
module NarrativeHelper
  EVENT_TYPES = { "decision" => "décision", "encounter" => "rencontre", "revelation" => "révélation",
                  "conflict" => "conflit", "journey" => "voyage", "obstacle" => "obstacle", "action" => "action",
                  "state" => "situation", "resolution" => "dénouement" }.freeze
  PARTICIPANT_ROLES = { "agent" => "agit", "patient" => "subit", "witness" => "témoin", "location" => "lieu",
                        "object" => "objet" }.freeze
  EVENT_FILTERS = { "all" => "Tous", "proposed" => "Sans citation", "corrected" => "Corrigés",
                    "rejected" => "Rejetés", "flashback" => "Analepses", "unresolved" => "Noms non résolus" }.freeze

  # Pastille de statut d'un événement (styles rds-status du pipeline).
  def event_status_badge(event)
    label, status = if event.sources["verification"] == "corrected" then ["corrigé", :partial]
                    else
                      { "verified" => ["vérifié", :done], "human_validated" => ["validé", :done],
                        "proposed" => ["sans citation", :pending], "rejected" => ["rejeté", :failed] }
                        .fetch(event.validation_status, [event.validation_status, :pending])
                    end
    tag.span(label, class: "rds-status rds-status--#{status}")
  end

  def event_type_label(type) = EVENT_TYPES.fetch(type, type)

  # « ●●●○○ » : importance de 1 à 5.
  def event_importance(event)
    tag.span(("●" * event.importance) + ("○" * (5 - event.importance)), title: "importance #{event.importance}/5",
                                                                        class: "text-muted")
  end

  # « Fogg (agit), Passepartout (témoin) »
  def event_participants(event)
    event.narrative_participants.sort_by { |p| [PARTICIPANT_ROLES.keys.index(p.role), p.entity.name] }
         .map { |p| "#{p.entity.name} (#{PARTICIPANT_ROLES.fetch(p.role, p.role)})" }.join(", ")
  end
end
