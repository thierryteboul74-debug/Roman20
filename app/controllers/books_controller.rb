class BooksController < ApplicationController
  # Avant show et destroy, on va chercher le livre une seule fois
  before_action :set_book, only: %i[show analysis analysis_progress]
  # Suppression définitive : un admin peut viser n'importe quel livre, même en cours d'import
  before_action :set_book_for_deletion, only: %i[confirm_destroy destroy]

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

    # Analyse du PDF importé : progression affichée en direct, uniquement pendant l'analyse
    @analysis = Roman::ReaderAnalysis.new(@book)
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

  # GET /books/:id/analysis_progress : progression rechargée en direct (turbo-frame)
  # variant=live : barre de la page du livre ; sinon le détail des étapes (page d'analyse)
  def analysis_progress
    render partial: "books/analysis_progress_frame",
           locals: { analysis: Roman::ReaderAnalysis.new(@book), variant: params[:variant] == "live" ? "live" : "full" }
  end

  # GET /books/analyses_progress : analyses en cours de l'utilisateur, dans la navbar (turbo-frame)
  def analyses_progress
    render partial: "shared/analyses_in_progress_frame",
           locals: { analyses: Roman::ReaderAnalysis.in_progress(current_user) }
  end

  # GET /books/:id/confirm_destroy : ce que la suppression définitive va effacer, avant de la confirmer (admin)
  def confirm_destroy
    @purge = Roman::BookPurge.new(@book)
    @inventory = @purge.inventory
  end

  # DELETE /books/:id : supprime DÉFINITIVEMENT le livre du Catalogue et de la base, pour tous les lecteurs
  # (admin). Il faut avoir retapé le titre exact sur la page de confirmation.
  def destroy
    unless params[:confirmation_title].to_s.squish == @book.title.to_s.squish
      return redirect_to confirm_destroy_book_path(@book),
                         alert: "Le titre saisi ne correspond pas : le livre n'a pas été supprimé.",
                         status: :see_other
    end

    Roman::BookPurge.call(@book)
    redirect_to books_path, notice: "« #{@book.title} » a été supprimé définitivement.", status: :see_other
  rescue Roman::BookPurge::Refused => e
    redirect_to confirm_destroy_book_path(@book), alert: e.message, status: :see_other
  end

  private

  # Retrouve le livre grâce à l'id présent dans l'URL (un livre en cours d'import : son importateur seulement)
  def set_book
    @book = Book.visible_to(current_user).find(params[:id])
  end

  def set_book_for_deletion
    @book = Book.find(params[:id])
    authorize @book, :destroy?
  end
end
