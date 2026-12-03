# API JSON de la page SANDPIT : journal d'EXPLORATION du lecteur dans le graphe (étape 5.3), strictement
# personnel (utilisateur connecté). Aucun appel IA.
#  POST /api/v1/works/:work_id/exploration { events: [{ kind, entity_id?, relation_id?, chunk_id?,
#                                                       chapter_from?, chapter_to?, payload? }, …] }
#      -> enregistre un lot de gestes (envoyé par paquets depuis l'interface).
#  GET  /api/v1/works/:work_id/exploration
#      -> carte du lecteur sur le graphe ACTIF : entités visitées, liens parcourus, frontière (voisins à
#         découvrir), fil d'Ariane, couverture par chapitre, questions posées, progression.
# Les gestes faits sur un ancien graphe sont reportés sur le graphe actif par la clé stable des entités
# (« character:phileas fogg ») : un retraitement ne fait pas perdre la carte.
module Api
  module V1
    class ExplorationsController < BaseController
      MAX_BATCH = 100

      before_action :set_graph

      def create
        events = Array(params.require(:events)).first(MAX_BATCH).filter_map { |raw| build_event(raw) }
        ExplorationEvent.transaction { events.each(&:save!) }
        render json: { recorded: events.size }, status: :created
      end

      def show
        render json: Roman::ExplorationMap.new(current_user, @book, @graph).call
      end

      private

      def set_graph
        @book = Book.find(params[:work_id])
        @graph = @book.active_graph_version or raise ActiveRecord::RecordNotFound, "aucun graphe actif"
      end

      # Gestes envoyés par l'interface : références vérifiées sur le graphe ACTIF (et son corpus).
      def build_event(raw)
        raw = raw.permit(:kind, :entity_id, :relation_id, :chunk_id, :chapter_from, :chapter_to, payload: {})
        return unless ExplorationEvent::CLIENT_KINDS.include?(raw[:kind])

        event = ExplorationEvent.new(user: current_user, book: @book, graph_version: @graph, kind: raw[:kind],
                                     chapter_from: raw[:chapter_from].presence&.to_i,
                                     chapter_to: raw[:chapter_to].presence&.to_i,
                                     payload: raw[:payload].to_h.slice("source", "label").transform_values { |v| v.to_s.first(120) })
        event.entity = @graph.entities.find_by(id: raw[:entity_id]) if raw[:entity_id].present?
        event.relation = @graph.relations.find_by(id: raw[:relation_id]) if raw[:relation_id].present?
        event.chunk = @graph.corpus_version.chunks.find_by(id: raw[:chunk_id]) if raw[:chunk_id].present?
        valid_reference?(event) ? event : nil
      end

      def valid_reference?(event)
        case event.kind
        when "entity_opened", "entity_expanded" then event.entity.present?
        when "relation_opened" then event.relation.present?
        when "passage_opened" then event.chunk.present?
        when "chapters_viewed" then event.chapter_from.present? || event.chapter_to.present?
        end
      end
    end
  end
end
