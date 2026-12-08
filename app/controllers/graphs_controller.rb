# Roman 2.0 : écran Explorer d'un livre. Quatre zones : la frise du récit, la carte (graphe dessiné par
# graph_controller.js à partir de l'API JSON api/v1/works/:id/graph), la fiche de l'entité choisie
# (EntitiesController) et un chat pour en parler sans quitter la carte (chats/_panel). « Mon exploration »
# et « Mes questions » sont dans la barre latérale (explorations/_sidebar). Le fil d'Ariane propose deux autres livres.
class GraphsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/graph
  def show
    enter_universe(@book)
    @chapters = Roman::GraphExplorer.new(@graph, user: current_user).timeline[:chapters]
    # Marque-page du lecteur (partagé avec le chat) : la frise s'ouvre sur ce qu'il a déjà lu
    @reading_limit = Roman::Rag::Perspective.reading_limit_for(current_user, @book)
    @chat = explorer_chat
    @recent_books = other_recent_books
    @exploration_sidebar = true
  end

  private

  # Fil d'Ariane : les deux autres livres de la bibliothèque consultés le plus récemment (dernière conversation),
  # sinon les derniers ajoutés. Aucune colonne en base : on s'appuie sur les conversations.
  def other_recent_books
    library = current_user.users_books.where.not(book_id: @book.id)
    ids = current_user.chats.where(book_id: library.select(:book_id)).group(:book_id)
                      .order(Arel.sql("MAX(chats.updated_at) DESC")).limit(2).pluck(:book_id)
    ids += library.where.not(book_id: ids).order(created_at: :desc).limit(2 - ids.size).pluck(:book_id) if ids.size < 2
    books = Book.visible_to(current_user).includes(:author).where(id: ids).index_by(&:id)
    ids.filter_map { |id| books[id] }
  end

  # Chat de l'Explorer : la conversation demandée (?chat=, depuis « Mes questions »), sinon la page blanche du livre,
  # réutilisée comme dans le Chat (ChatsController#create) : elle n'apparaît dans aucun historique tant qu'elle est vide.
  def explorer_chat
    discussions = current_user.chats.discussions.where(book: @book)
    (params[:chat].present? && discussions.find_by(id: params[:chat])) ||
      discussions.where(alteration_type: nil).where.missing(:messages).first ||
      discussions.create!(title: Chat::DEFAULT_TITLE, mode: "discussion")
  end
end
