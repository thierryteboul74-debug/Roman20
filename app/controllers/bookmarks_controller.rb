# Marque-page du lecteur pour un livre : position du dernier chapitre lu (users_books.reading_limit_chapter).
# Paramètre lecteur/livre partagé par le chat (anti-spoiler, personas Narrateur et Personnage) et l'Explorer.
# PATCH /books/:book_id/bookmark  chapter=<position> (vide : marque-page retiré) ; chat_id : depuis un chat,
# l'anti-spoiler de la conversation est activé et son en-tête mis à jour.
class BookmarksController < ApplicationController
  def update
    @book = Book.visible_to(current_user).find(params[:book_id])
    position = params[:chapter].presence&.to_i
    return head :unprocessable_entity if position && !readable?(position)

    UsersBook.find_or_create_by!(user: current_user, book: @book).update!(reading_limit_chapter: position)
    chat = current_user.chats.find_by(id: params[:chat_id], book: @book) if params[:chat_id].present?
    chat&.update!(setup: chat.setup.merge("spoiler_guard" => true)) if position
    respond(chat, position)
  end

  private

  # Un vrai chapitre du livre (le préambule, qui résume toute l'intrigue, n'est pas un marque-page)
  def readable?(position)
    corpus = @book.active_graph_version&.corpus_version
    corpus.present? && corpus.chapters.where.not(title: Chapter::PREAMBLE_TITLE).exists?(position: position)
  end

  def respond(chat, position)
    respond_to do |format|
      format.turbo_stream do
        next head(:no_content) unless chat

        render turbo_stream: turbo_stream.replace("chat_perspective", partial: "chats/perspective",
                                                                      locals: { chat: chat })
      end
      format.json { render json: { chapter: position } }
      format.html { redirect_back fallback_location: universe_book_path(@book), status: :see_other }
    end
  end
end
