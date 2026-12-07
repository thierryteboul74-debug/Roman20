# Roman 2.0 : base de l'API JSON de la page du graphe (graph_controller.js et exploration_controller.js).
#  - Accès : lecteurs connectés, livre dont le graphe actif est finalisé (CorpusExplorationPolicy#explore?) ;
#    les routes sont au format JSON : sans session, Devise répond 401 ; sans droit, 403 (aucune redirection).
#  - Pas de jeton CSRF : toute requête d'écriture doit avoir un corps JSON, ce qu'un site tiers ne peut pas
#    envoyer sans autorisation CORS.
#  - Aucun appel IA.
module Api
  module V1
    class BaseController < ApplicationController
      skip_forgery_protection
      before_action :require_json_body, unless: -> { request.get? || request.head? }
      before_action :set_graph
      before_action -> { authorize @book, :explore?, policy_class: CorpusExplorationPolicy }

      rescue_from ActiveRecord::RecordNotFound do |e|
        render json: { error: e.message }, status: :not_found
      end

      private

      def user_not_authorized
        render json: { error: "exploration indisponible pour ce livre" }, status: :forbidden
      end

      def require_json_body
        return if request.media_type == "application/json"

        render json: { error: "corps JSON attendu (Content-Type: application/json)" }, status: :unsupported_media_type
      end

      def set_graph
        @book = Book.visible_to(current_user).find(params[:work_id])
        @graph = @book.active_graph_version or raise ActiveRecord::RecordNotFound, "aucun graphe actif"
      end
    end
  end
end
