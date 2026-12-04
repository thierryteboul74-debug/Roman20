# Roman 2.0 : page SANDPIT (/sandpit), PROVISOIRE, à retirer quand l'application sera finalisée.
# Elle charge l'application React du banc de test RAG + GraphRAG (frontend/), compilée dans
# public/sandpit_assets/ par `cd frontend && npm run build`. L'application appelle l'API /api/v1.
# Réservée aux utilisateurs connectés (authenticate_user! hérité d'ApplicationController).
class SandpitController < ApplicationController
  ASSETS = Rails.root.join("public/sandpit_assets")

  def show
    authorize :sandpit, :show?
    @built = ASSETS.join("sandpit.js").exist?
    # Paramètre de version : le navigateur recharge les fichiers après chaque nouvelle compilation.
    @version = @built ? ASSETS.join("sandpit.js").mtime.to_i : 0
    render layout: false
  end
end
