# Pipeline narratif (docs/NARRATIVE_BACKBONE_PHASE0.md) : construit le Narrative Backbone d'un graphe FINALISÉ,
# sans relancer l'ingestion. Étape complémentaire du pipeline : lancée après l'activation du graphe
# (Roman::BuildBackboneJob, depuis Roman::Pipeline) ou à la main (bin/rails roman:narrative BOOK_ID=…).
#
# Couches construites : fiches personnages (WI-1a). Les événements, liens causaux, arcs et états s'ajouteront ici
# comme étapes successives, chacune idempotente.
#
# Idempotent et reprenable, comme Roman::Pipeline :
#  - même empreinte (prompts, modèle, réglages, résumés servis) et backbone finalisé : rien à refaire ;
#  - backbone en construction avec cette empreinte : reprise là où il s'est arrêté ;
#  - sinon nouvelle version ; un backbone encore ouvert avec une autre empreinte est abandonné (un seul run
#    narrative_build ouvert par corpus).
# Activation (:auto) : le backbone d'un graphe actif est mis en service s'il n'y en a pas, ou s'il remplace un
# backbone d'un autre graphe ou d'une version antérieure. :always force l'activation.
module Roman
  module Narrative
    class Builder
      def self.call(graph, activate: :auto, gateway: Roman::Ai::Gateway.new, log: ->(_msg) {})
        new(graph, activate, gateway, log).call
      end

      def initialize(graph, activate, gateway, log)
        @graph = graph
        @activate = activate
        @gateway = gateway
        @log = log
      end

      def call
        unless @graph.status == "finalized"
          raise ArgumentError,
                "graphe #{@graph.id} non finalisé : pas de backbone narratif"
        end

        backbone = open_or_reuse
        build!(backbone) unless backbone.status == "finalized"
        activate!(backbone.reload)
        @log.call("Backbone narratif #{backbone.id} (v#{backbone.version}) : #{backbone.reload.activation_state}")
        backbone
      end

      private

      def open_or_reuse
        sha = Prompt.backbone_sha256(@graph.corpus_version)
        existing = @graph.narrative_backbones.where(prompt_sha256: sha,
                                                    status: NarrativeBackbone::OPEN_STATUSES + %w[finalized])
                         .order(:id).last
        return existing if existing

        NarrativeBackbone.where(corpus_version_id: @graph.corpus_version_id, status: NarrativeBackbone::OPEN_STATUSES)
                         .find_each { |stale| stale.discard!("remplacé : autre empreinte (prompt, réglages ou résumés)") }
        NarrativeBackbone.start_build!(graph_version: @graph, prompt_sha256: sha,
                                       items_expected: ProfileWriter.candidates(@graph).size)
      end

      def build!(backbone)
        @log.call("Backbone narratif #{backbone.id} (v#{backbone.version}, graphe #{@graph.id}) : construction")
        profiles = ProfileWriter.call(backbone, gateway: @gateway, log: @log)
        backbone.start_consolidation! if backbone.status == "building"
        backbone.finalize!(profiles: profiles.slice(:total, :skipped, :rejected))
      end

      def activate!(backbone)
        return if backbone.activation_state == "active"
        return if @graph.reload.activation_state != "active" && @activate != :always

        current = NarrativeBackbone.active.find_by(book_id: @graph.book_id)
        replace = current.nil? || current.graph_version_id != @graph.id || current.version < backbone.version
        backbone.activate! if @activate == :always || replace
      end
    end
  end
end
