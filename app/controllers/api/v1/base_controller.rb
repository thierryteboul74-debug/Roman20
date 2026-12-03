# Roman 2.0 : base de l'API JSON de la page SANDPIT (/sandpit), page provisoire de test du RAG + GraphRAG,
# à retirer quand l'application sera finalisée.
#  - Accès réservé aux utilisateurs connectés (session Devise, héritée d'ApplicationController) ;
#    les routes sont au format JSON : sans session, Devise répond 401 au lieu de rediriger.
#  - Pas de jeton CSRF (l'application React ne le connaît pas). Protection équivalente : toute requête
#    d'écriture doit avoir un corps JSON, ce qu'un site tiers ne peut pas envoyer sans autorisation CORS.
#  - Chaque question posée est un appel IA payant, plafonné par le budget (ai_budgets).
module Api
  module V1
    class BaseController < ApplicationController
      skip_forgery_protection
      before_action :require_json_body, unless: -> { request.get? || request.head? }

      rescue_from ActiveRecord::RecordNotFound do |e|
        render json: { error: e.message }, status: :not_found
      end

      private

      def require_json_body
        return if request.media_type == "application/json"

        render json: { error: "corps JSON attendu (Content-Type: application/json)" }, status: :unsupported_media_type
      end
    end
  end
end
