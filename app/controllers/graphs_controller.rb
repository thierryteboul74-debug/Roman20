# Roman 2.0 : écran Explorer d'un livre. Quatre zones : la frise du récit, la carte (graphe dessiné par
# graph_controller.js à partir de l'API JSON api/v1/works/:id/graph), la fiche de l'entité choisie
# (EntitiesController) et un chat pour en parler sans quitter la carte (chats/_panel). « Mon exploration »
# et « Mes questions » sont dans la barre latérale (explorations/_sidebar).
class GraphsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/graph
  def show
    enter_universe(@book)
    @chapters = Roman::GraphExplorer.new(@graph, user: current_user).timeline[:chapters]
    # Marque-page du lecteur (partagé avec le chat) : la frise s'ouvre sur ce qu'il a déjà lu
    @reading_limit = Roman::Rag::Perspective.reading_limit_for(current_user, @book)
    @chat = explorer_chat
    @exploration_sidebar = true
  end

  private

  # Chat de l'Explorer : la conversation demandée (?chat=, depuis « Mes questions »), sinon la page blanche du livre,
  # réutilisée comme dans le Chat (ChatsController#create) : elle n'apparaît dans aucun historique tant qu'elle est vide.
  def explorer_chat
    discussions = current_user.chats.discussions.where(book: @book)
    (params[:chat].present? && discussions.find_by(id: params[:chat])) ||
      discussions.where(alteration_type: nil).where.missing(:messages).first ||
      discussions.create!(title: Chat::DEFAULT_TITLE, mode: "discussion")
  end
end
