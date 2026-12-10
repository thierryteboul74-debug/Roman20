# Roman 2.0 : étape complémentaire du pipeline, lancée après l'activation d'un graphe (Roman::Pipeline) :
# construit le Narrative Backbone de ce graphe (fiches personnages pour l'Explorer, puis structure narrative).
# Le livre est déjà « prêt » (Chat, Explorer) : cette étape ne retarde rien et son échec n'affecte pas le livre ;
# relancée, elle reprend là où elle s'était arrêtée sans repayer les appels déjà faits.
module Roman
  class BuildBackboneJob < ApplicationJob
    queue_as :default

    # layers : couches demandées (nil : narrative.layers de config/roman_ai.yml).
    def perform(graph_id, activate = "auto", layers = nil)
      graph = GraphVersion.find_by(id: graph_id)
      return unless graph&.status == "finalized"

      Roman::Narrative::Builder.call(graph, activate: activate == "always" ? :always : :auto, layers: layers,
                                            log: ->(message) { Rails.logger.info("[Roman::Narrative] #{message}") })
    end
  end
end
