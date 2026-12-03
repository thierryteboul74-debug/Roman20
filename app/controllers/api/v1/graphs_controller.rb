# API JSON de la page SANDPIT : exploration PROGRESSIVE du Knowledge Graph actif (utilisateurs connectés).
#  GET /api/v1/works/:work_id/graph?types=character,location&nodes=25&edges=60&min_confidence=50
#      -> les entités les plus mentionnées (types filtrés) et les liens les plus sûrs ENTRE elles.
#  GET /api/v1/works/:work_id/graph/entities/:id?types=…&limit=8&min_confidence=…
#      -> détail d'une entité (alias, description, chapitres) et ses N meilleurs liens (voisins à ajouter).
#      + questions déjà résolues sur cette entité (les siennes, et celles d'autres lecteurs réutilisées
#        au moins une fois) : les reposer resservira la réponse conservée, sans nouveau calcul.
#  GET /api/v1/works/:work_id/graph/timeline
#      -> frise du livre : par chapitre, mentions, entités distinctes et relations prouvées.
#
# Filtre par CHAPITRES (frise) : chapter_from / chapter_to (positions, bornes incluses).
#  - entités : seulement celles mentionnées dans ces chapitres ; compteurs limités à ces chapitres ;
#  - relations : seulement celles qui ont au moins une PREUVE (citation) dans ces chapitres.
#  « Un chapitre » = from = to ; « marque-page jusqu'au chapitre N » = to seul.
module Api
  module V1
    class GraphsController < BaseController
      before_action :set_explorer

      def show = render(json: @explorer.overview)

      def entity = render(json: @explorer.entity(params[:id]))

      def timeline = render(json: @explorer.timeline)

      private

      def set_explorer
        graph = Book.find(params[:work_id]).active_graph_version
        raise ActiveRecord::RecordNotFound, "aucun graphe actif" unless graph

        @explorer = Roman::GraphExplorer.new(graph, user: current_user, params: params)
      end
    end
  end
end
