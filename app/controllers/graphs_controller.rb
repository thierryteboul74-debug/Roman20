# Roman 2.0 : écran Explorer d'un livre.
# Quatre zones : la frise du récit, la carte interactive, la fiche de
# l'entité choisie et un chat pour en parler sans quitter la carte.
# Le fil d'Ariane propose deux autres livres.

class GraphsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/graph
  def show
    enter_universe(@book)

    @chapters = Roman::GraphExplorer.new(
      @graph,
      user: current_user
    ).timeline[:chapters]

    # Marque-page du lecteur partagé avec le chat
    @reading_limit = Roman::Rag::Perspective.reading_limit_for(
      current_user,
      @book
    )
    # Le lecteur peut l'avoir désactivé dans l'Explorer : il le retrouve tel quel au rechargement
    @bookmark_active = BookmarksController.explorer_active?(cookies, current_user, @book, @reading_limit)

    @discussion_chat = explorer_chat
    # ?what_if=1 (porte « Imaginer une autre trajectoire » de Mon univers) : le chat s'ouvre sur l'onglet « Et si… ? »
    @chat = params[:what_if].present? ? what_if_chat : @discussion_chat
    @recent_books = other_recent_books
  end

  private

  # Fil d'Ariane : les deux autres livres de la bibliothèque
  # consultés le plus récemment, sinon les derniers ajoutés.
  def other_recent_books
    library = current_user.users_books.where.not(book_id: @book.id)

    ids = current_user.chats
                      .where(book_id: library.select(:book_id))
                      .group(:book_id)
                      .order(Arel.sql("MAX(chats.updated_at) DESC"))
                      .limit(2)
                      .pluck(:book_id)

    if ids.size < 2
      ids += library.where.not(book_id: ids)
                    .order(created_at: :desc)
                    .limit(2 - ids.size)
                    .pluck(:book_id)
    end

    books = Book.visible_to(current_user)
                .includes(:author)
                .where(id: ids)
                .index_by(&:id)

    ids.filter_map { |id| books[id] }
  end

  # Onglet « Et si… ? » : l'histoire « Un événement » vide du lecteur, sinon une nouvelle, avec ses points de départ
  # tirés du Narrative Backbone (même règle que ChatsController#create).
  def what_if_chat
    chat = current_user.chats.alternatives.where(book: @book, alteration_type: "evenement").where.missing(:messages).first ||
           current_user.chats.new(book: @book, mode: "alternative", alteration_type: "evenement",
                                  title: Chat::DEFAULT_TITLE, suggestions_enabled: true)
    Roman::WhatIf::Starters.assign(chat) if Roman::WhatIf::Starters.needed?(chat)
    chat.save!
    chat
  end

  # Chat de l'Explorer : reprend la conversation demandée,
  # réutilise une conversation vide ou en crée une nouvelle.
  # Une conversation vide n'apparaît pas dans l'historique.
  # ?chat=… (reprise depuis l'historique) : cette conversation ; sinon une page blanche, marquée comme née dans
  # l'Explorer (Chat#explorer?) pour que l'historique la rouvre ici, avec ses messages.
  def explorer_chat
    discussions = current_user.chats.discussions.where(book: @book)
    return discussions.find_by(id: params[:chat]) if params[:chat].present? && discussions.exists?(id: params[:chat])

    chat = discussions.where(alteration_type: nil).where.missing(:messages).first ||
           discussions.new(title: Chat::DEFAULT_TITLE, mode: "discussion")
    chat.setup = chat.setup.merge("origin" => Chat::EXPLORER_ORIGIN)
    chat.save!
    chat
  end
end
