class BooksController < ApplicationController
  # Avant show et destroy, on va chercher le livre une seule fois
  before_action :set_book, only: %i[show destroy analysis analysis_progress]

  # GET /books : affiche la bibliothèque
  def index
    # Charge les auteurs et les genres pour éviter les requêtes répétées
    @books = Book.visible_to(current_user).includes(:author, :genres).order(:title)
  end

  # GET /books/catalogue : affiche tous les livres disponibles
  # Un livre en cours d'import n'y apparaît que pour son importateur (badge « en cours de traitement »).
  def catalogue
    @books = Book.visible_to(current_user).includes(:author, :genres).order(:title)
  end

  # GET /books/:id : affiche un seul livre
  def show
    # @book est déjà rempli par set_book

    # Suggestions : les autres livres du même auteur
    @same_author_books = @book.author.books.visible_to(current_user).where.not(id: @book.id)
  end

  # GET /books/new : affiche le formulaire de création
  def new
    # Livre vide, utilisé par le formulaire (simple_form_for @book)
    @book = Book.new
  end

  # POST /books : reçoit le PDF du roman, crée le livre et lance l'analyse complète
  # (texte, indexation, résumés, personnages et relations) en arrière-plan.
  # Un PDF déjà analysé n'est ni retraité ni repayé : on ouvre directement son analyse.
  def create
    result = Roman::PdfBookImport.call(user: current_user, file: params.dig(:book, :pdf))
    notice = "Ce roman a déjà été analysé : le voici dans ta bibliothèque." if result.already_analyzed
    redirect_to analysis_book_path(result.book), notice: notice
  rescue Roman::PdfBookImport::InvalidPdf => e
    @book = Book.new
    flash.now[:alert] = e.message
    render :new, status: :unprocessable_entity
  end

  # GET /books/:id/analysis : progression de l'analyse, puis son résultat (version lecteur)
  def analysis
    @analysis = Roman::ReaderAnalysis.new(@book)
  end

  # GET /books/:id/analysis_progress : barre de progression rechargée toutes les 5 s (turbo-frame)
  def analysis_progress
    render partial: "books/analysis_progress_frame", locals: { analysis: Roman::ReaderAnalysis.new(@book) }
  end

  # DELETE /books/:id : supprime le livre
  def destroy
    # Roman 2.0 : un livre qui a un corpus (PDF traité)
    # ne peut pas être supprimé
    if @book.destroy
      redirect_to books_path,
                  notice: "Le livre a bien été supprimé.",
                  status: :see_other
    else
      redirect_to book_path(@book),
                  alert: "Ce livre a un corpus Roman 2.0 : il ne peut pas être supprimé.",
                  status: :see_other
    end
  end

  private

  # Retrouve le livre grâce à l'id présent dans l'URL (un livre en cours d'import : son importateur seulement)
  def set_book
    @book = Book.visible_to(current_user).find(params[:id])
  end
end
