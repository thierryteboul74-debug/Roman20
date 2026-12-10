# Pipeline narratif (docs/NARRATIVE_BACKBONE_PHASE0.md) : construit le Narrative Backbone d'un graphe FINALISÉ,
# sans relancer l'ingestion. Étape complémentaire du pipeline : lancée après l'activation du graphe
# (Roman::BuildBackboneJob, depuis Roman::Pipeline) ou à la main (bin/rails roman:narrative BOOK_ID=…).
#
# Couches construites, chacune idempotente :
#  - profiles : fiches personnages (WI-1a), toujours ;
#  - events   : registre des événements (WI-1b), si demandé (narrative.layers dans config/roman_ai.yml, ou
#               LAYERS=profiles,events pour roman:narrative) ;
#  - branches : embranchements proposés par le What If (BranchPass), à partir du registre (demander « branches »
#               ajoute « events »). Liens causaux, arcs et états s'ajouteront ici.
# Les couches font partie de l'empreinte : un backbone avec événements est une autre version que celui des seules
# fiches (les fiches déjà payées sont rejouées par le cache de la passerelle).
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
      LAYERS = %w[profiles events branches].freeze

      def self.call(graph, activate: :auto, layers: nil, gateway: Roman::Ai::Gateway.new, log: ->(_msg) {})
        new(graph, activate, self.layers(layers), gateway, log).call
      end

      # Couches à construire : celles demandées (sinon narrative.layers), fiches personnages toujours comprises.
      def self.layers(requested = nil)
        list = Array(requested.presence || RomanAi.config.narrative.layers).map { |layer| layer.to_s.strip }
        unknown = list - LAYERS
        raise ArgumentError, "couche narrative inconnue : #{unknown.join(', ')} (#{LAYERS.join(', ')})" if unknown.any?

        list += ["events"] if list.include?("branches")
        LAYERS & (["profiles"] + list)
      end

      def initialize(graph, activate, layers, gateway, log)
        @graph = graph
        @activate = activate
        @layers = layers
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
        sha = Prompt.backbone_sha256(@graph.corpus_version, @layers)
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
        stats = { profiles: ProfileWriter.call(backbone, gateway: @gateway, log: @log).slice(:total, :skipped, :rejected) }
        stats[:events] = EventRegistry.call(backbone, gateway: @gateway, log: @log) if @layers.include?("events")
        stats[:branches] = BranchPass.call(backbone, gateway: @gateway, log: @log) if @layers.include?("branches")
        backbone.start_consolidation! if backbone.status == "building"
        backbone.finalize!(stats.merge(layers: @layers))
      end

      def activate!(backbone)
        if @activate == :always
          backbone.activate! unless backbone.activation_state == "active"
        else
          backbone.promote!
        end
      end
    end
  end
end
