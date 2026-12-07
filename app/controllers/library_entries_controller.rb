# Ma bibliothèque : ajouter un livre du Catalogue ou l'en retirer, sans quitter la page (Turbo Stream).
# Le livre n'est jamais copié : seul le lien users_books est créé ou supprimé.
class LibraryEntriesController < ApplicationController
  before_action :set_book

  # POST /books/:book_id/library_entry
  def create
    current_user.users_books.find_or_create_by!(book: @book)
    respond(in_library: true, message: "« #{@book.title} » ajouté à ta bibliothèque.")
  end

  # DELETE /books/:book_id/library_entry
  # Un livre en cours d'import reste dans la bibliothèque de son importateur : c'est ce lien qui le lui rend visible.
  def destroy
    if @book.importing?
      return respond(in_library: true, message: "Ce livre est en cours de traitement : il reste dans ta bibliothèque.")
    end

    current_user.users_books.where(book: @book).destroy_all
    respond(in_library: false, message: "« #{@book.title} » retiré de ta bibliothèque.")
  end

  private

  def set_book
    @book = Book.visible_to(current_user).find(params[:book_id])
  end

  # Clic depuis Ma bibliothèque : la page est rafraîchie pour refléter le retrait (ou l'annulation)
  def library_page? = params[:context] == "library"

  def respond(in_library:, message:)
    respond_to do |format|
      format.turbo_stream do
        render "library_entries/update",
               locals: { book: @book, in_library: in_library, message: message, library_page: library_page? }
      end
      format.html { redirect_back fallback_location: catalogue_books_path, notice: message, status: :see_other }
    end
  end
end
