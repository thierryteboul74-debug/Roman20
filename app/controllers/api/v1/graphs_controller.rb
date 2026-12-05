# Données du graphe actif d'un livre, dessiné par graph_controller.js. Aucun appel IA.
#  GET /api/v1/works/:work_id/graph?types=character,location&nodes=25&edges=60&min_confidence=50
#      -> les entités les plus mentionnées (types filtrés) et les liens les plus sûrs ENTRE elles.
# Filtre par chapitres (chapter_from / chapter_to) : voir Roman::GraphExplorer. « Un chapitre » = from = to ;
# « marque-page jusqu'au chapitre N » = to seul.
module Api
  module V1
    class GraphsController < BaseController
      def show
        render json: Roman::GraphExplorer.new(@graph, user: current_user, params: params).overview
      end
    end
  end
end
