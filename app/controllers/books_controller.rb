class BooksController < ApplicationController
  # Avant show et destroy, on va chercher le livre une seule fois (voir set_book plus bas)
  before_action :set_book, only: [:show, :destroy]
  # GET /books : affiche la liste de tous les livres
  def index
     # includes charge auteurs et genres d'un coup (l'étagère les affiche pour chaque livre)
    @books = Book.includes(:author, :genres).order(:title)
  end

  # GET /books/:id : affiche un seul livre
  def show
    # Rien à écrire : @book est déjà rempli par set_book
    # Suggestions : les autres livres du même auteur.
    # @book.author.books = tous les livres de l'auteur, where.not(id: @book.id) enlève le livre affiché
    @same_author_books = @book.author.books.where.not(id: @book.id)
  end

  # GET /books/new : affiche le formulaire de création
  def new
    # Livre vide, utilisé par le formulaire (simple_form_for @book)
    @book = Book.new
  end

  # POST /books : enregistre le livre envoyé par le formulaire
  def create
    # book_params filtre les champs autorisés (sécurité)
    @book = Book.new(book_params)
    if @book.save
      # Succès : on va sur la page du livre créé
      redirect_to book_path(@book), notice: "Le livre a bien été ajouté."
    else
      # Échec (ex : titre vide) : on réaffiche le formulaire avec les erreurs.
      render :new, status: :unprocessable_entity
    end
  end

  # DELETE /books/:id : supprime le livre
  def destroy
    # Roman 2.0 : un livre qui a un corpus (PDF traité) ne peut pas être supprimé (destroy renvoie false)
    if @book.destroy
      # On est redirigé vers la page index, une fois le livre supprimé
      redirect_to books_path, notice: "Le livre a bien été supprimé.", status: :see_other
    else
      redirect_to book_path(@book), alert: "Ce livre a un corpus Roman 2.0 : il ne peut pas être supprimé.",
                                    status: :see_other
    end
  end

  private
  # Retrouve le livre grâce à l'id présent dans l'URL
  def set_book
    @book = Book.find(params[:id])
  end

  # protection contre les ajouts de champs non souhaité
  def book_params
    params.require(:book).permit(
      :title, :description, :awards, :publication_year,
      :page_number, :author_id, genre_ids: []
    )
  end
end
