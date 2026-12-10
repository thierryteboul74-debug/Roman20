# Marque-page du lecteur pour un livre : position du dernier chapitre lu (users_books.reading_limit_chapter).
# Paramètre lecteur/livre partagé par le chat (anti-spoiler, personas Narrateur et Personnage) et l'Explorer.
# PATCH /books/:book_id/bookmark  chapter=<position> (vide : marque-page retiré) ; chat_id : depuis un chat,
# l'anti-spoiler de la conversation est activé et son en-tête mis à jour.
# PATCH /books/:book_id/bookmark  active=0|1 (sans chapter) : marque-page de l'Explorer désactivé ou réactivé, sans
# oublier le chapitre enregistré ni toucher au chat (cookie du lecteur, voir .explorer_active?).
# Un cookie à part, pas la session : la session est un cookie que chaque réponse réécrit avec sa propre copie, et les
# requêtes lancées en même temps que le PATCH (résumé, carte) effaçaient le choix du lecteur.
class BookmarksController < ApplicationController
  # Le marque-page de l'Explorer s'applique-t-il à ce livre ? Il faut un chapitre enregistré, et que le lecteur ne
  # l'ait pas désactivé.
  def self.explorer_active?(cookies, user, book, reading_limit)
    reading_limit.present? && !explorer_off(cookies, user).include?(book.id)
  end

  # Ids des livres dont ce lecteur a désactivé le marque-page dans l'Explorer
  def self.explorer_off(cookies, user)
    cookies[explorer_cookie(user)].to_s.split(",").map(&:to_i)
  end

  def self.explorer_cookie(user)
    "explorer_bookmark_off_#{user.id}"
  end

  def update
    @book = Book.visible_to(current_user).find(params[:book_id])
    return toggle_explorer if params.key?(:active) && !params.key?(:chapter)

    position = params[:chapter].presence&.to_i
    return head :unprocessable_entity if position && !readable?(position)

    UsersBook.find_or_create_by!(user: current_user, book: @book).update!(reading_limit_chapter: position)
    chat = current_user.chats.find_by(id: params[:chat_id], book: @book) if params[:chat_id].present?
    chat&.update!(setup: chat.setup.merge("spoiler_guard" => true)) if position
    Roman::WhatIf::Starters.refresh!(chat) if chat # histoire alternative pas commencée : points de départ à la nouvelle limite
    respond(chat, position)
  end

  private

  def toggle_explorer
    off = self.class.explorer_off(cookies, current_user) - [@book.id]
    off << @book.id if params[:active] == "0"
    cookies.permanent[self.class.explorer_cookie(current_user)] = { value: off.join(","), httponly: true, same_site: :lax }
    head :no_content
  end

  # Un vrai chapitre du livre (ni le préambule, qui résume toute l'intrigue, ni le paratexte d'édition)
  def readable?(position)
    corpus = @book.active_graph_version&.corpus_version
    corpus.present? && corpus.chapters.in_story.exists?(position: position)
  end

  def respond(chat, position)
    respond_to do |format|
      format.turbo_stream do
        next head(:no_content) unless chat

        render turbo_stream: helpers.perspective_streams(chat)
      end
      format.json { render json: { chapter: position } }
      format.html { redirect_back fallback_location: universe_book_path(@book), status: :see_other }
    end
  end
end
