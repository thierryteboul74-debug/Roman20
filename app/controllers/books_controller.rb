class BooksController < ApplicationController
  # Avant les actions concernées, on va chercher le livre une seule fois
 before_action :set_book, only: %i[show universe analysis analysis_progress cover edit update]

# Suppression définitive : un admin peut viser n'importe quel livre, même en cours d'import
before_action :set_book_for_deletion, only: %i[confirm_destroy destroy]

# En-tête de la fiche : bouton de suppression et bandeau « demande en cours »
before_action :load_pending_deletion_request, only: %i[show universe]

  # GET /books : affiche la bibliothèque personnelle
  def index
    # Charge les auteurs et les genres pour éviter les requêtes répétées
    @sort = normalized_sort(params[:sort])
    @books = sort_books(current_user.books.includes(:author, :genres), @sort)

    # Carrousel : les 15 derniers livres ajoutés à la bibliothèque
    @recent_books = current_user.books.includes(:author, :genres)
                                .order("users_books.created_at DESC")
                                .limit(15)
  end

  # GET /books/catalogue : affiche tous les livres disponibles
  # Un livre en cours d'import n'y apparaît que pour son importateur.
  def catalogue
    @sort = normalized_sort(params[:sort])
    @books = sort_books(Book.visible_to(current_user).includes(:author, :genres), @sort)
    @library_book_ids = current_user.users_books.pluck(:book_id).to_set
  end

  # GET /books/:id : affiche un seul livre
  def show
    @in_library = current_user.users_books.exists?(book: @book)

    if @in_library && !@book.importing?
      return redirect_to universe_book_path(@book)
    end

    @same_author_books = @book.author.books
                              .visible_to(current_user)
                              .where.not(id: @book.id)

    @analysis = Roman::ReaderAnalysis.new(@book)
  end

  # GET /books/:id/universe : présentation du livre et espace d'exploration
  def universe
    return redirect_to analysis_book_path(@book) if @book.importing?

    enter_universe(@book)

    # Informations du livre et de la bibliothèque
    @in_library = current_user.users_books.exists?(book: @book)

    @same_author_books = @book.author.books
                              .visible_to(current_user)
                              .where.not(id: @book.id)

    # Historique récent des activités du lecteur
    activity = Roman::UniverseActivity.new(current_user, @book)
    @activities = activity.recent(limit: 10)

    # Exploration de l'univers
    @can_explore = CorpusExplorationPolicy.new(current_user, @book).explore?
    @suggested_entity = activity.suggested_entity if @can_explore
  end

  # GET /books/:id/history : historique des activités du lecteur pour ce roman
  # Regroupe les discussions, les explorations et les histoires alternatives.


  # GET /books/new : affiche le formulaire de création
  def new
    # Livre vide, utilisé par le formulaire (simple_form_for @book)
    @book = Book.new
  end

  # POST /books : reçoit le PDF du roman, crée le livre et lance l'analyse complète
  # (texte, indexation, résumés, personnages et relations) en arrière-plan.
  # Un PDF déjà analysé n'est ni retraité ni repayé : on ouvre directement son analyse.
  def create
    result = Roman::PdfBookImport.call(
      user: current_user,
      file: params.dig(:book, :pdf)
    )

    notice = "Ce roman a déjà été analysé : le voici dans ta bibliothèque." if result.already_analyzed

    redirect_to analysis_book_path(result.book), notice: notice
  rescue Roman::PdfBookImport::InvalidPdf => e
    @book = Book.new
    flash.now[:alert] = e.message

    render :new, status: :unprocessable_entity
  end

  # GET /books/:id/analysis : progression de l'analyse, puis son résultat
  def analysis
    @analysis = Roman::ReaderAnalysis.new(@book)
  end

  # GET /books/:id/analysis_progress : progression rechargée en direct (turbo-frame)
  # variant=live : barre de la page du livre ; sinon le détail des étapes.
  def analysis_progress
    render partial: "books/analysis_progress_frame",
           locals: {
             analysis: Roman::ReaderAnalysis.new(@book),
             variant: params[:variant] == "live" ? "live" : "full"
           }
  end

  # GET /books/analyses_progress : analyses en cours de l'utilisateur, dans la navbar
  def analyses_progress
    render partial: "shared/analyses_in_progress_frame",
           locals: {
             analyses: Roman::ReaderAnalysis.in_progress(current_user)
           }
  end

  # GET /books/:id/edit : éditer librement la fiche du livre (admin)
  def edit
    authorize @book

    @genres = Genre.order(:name)
  end

  # PATCH /books/:id : met à jour la fiche du livre
  # et protège les champs modifiés contre l'enrichissement automatique.
  def update
    authorize @book

    attrs = book_params
    author_name = attrs.delete(:author_name)
    new_genres = attrs.delete(:new_genres)
    genre_ids = Array(attrs.delete(:genre_ids)).reject(&:blank?).map(&:to_i)

    Book.transaction do
      @book.lock!
      @book.assign_attributes(attrs)

      @book.author = Author.find_or_create_by_full_name!(author_name) if author_name
      previous_genre_ids = @book.genre_ids.sort
      @book.genres = resolve_genres(genre_ids, new_genres)

      mark_manual_provenance!(@book, genres_changed: @book.genre_ids.sort != previous_genre_ids)

      @book.save!
    end

    redirect_to book_path(@book),
                notice: "Fiche du livre mise à jour.",
                status: :see_other
  rescue ActiveRecord::RecordInvalid
    @genres = Genre.order(:name)

    render :edit, status: :unprocessable_entity
  end

  # PATCH /books/:id/cover : téléverse une image de couverture
  # (stockée sur le service covers / Cloudinary).
  def cover
    authorize @book, :update_cover?

    Roman::Catalog::CoverUpload.call(
      book: @book,
      user: current_user,
      file: params.dig(:book, :cover) || params[:cover]
    )

    redirect_to book_path(@book),
                notice: "Couverture mise à jour.",
                status: :see_other
  rescue Roman::Catalog::CoverUpload::InvalidCover => e
    redirect_to book_path(@book),
                alert: e.message,
                status: :see_other
  end

  # GET /books/:id/confirm_destroy : inventaire avant suppression définitive
  def confirm_destroy
    @purge = Roman::BookPurge.new(@book)
    @inventory = @purge.inventory
  end

  # DELETE /books/:id : supprime définitivement le livre du catalogue
  # et de la base pour tous les lecteurs (admin).
  def destroy
    unless params[:confirmation_title].to_s.squish == @book.title.to_s.squish
      return redirect_to confirm_destroy_book_path(@book),
                         alert: "Le titre saisi ne correspond pas : le livre n'a pas été supprimé.",
                         status: :see_other
    end

    # Supprime le livre, prévient les lecteurs et clôt la demande éventuelle
    BookDeletion.call(@book, admin: current_user)

    redirect_to books_path,
                notice: "« #{@book.title} » a été supprimé définitivement.",
                status: :see_other
  rescue Roman::BookPurge::Refused => e
    redirect_to book_path(@book),
                alert: e.message,
                status: :see_other
  end

  # DELETE /books/:id/discard_import : supprime un livre dont l'import n'a pas abouti (PDF scanné, analyse
  # interrompue). Rien n'a rejoint le Catalogue : pas de titre à retaper.
  def discard_import
    book = Book.find(params[:id])
    authorize book, :discard_import?
    unless %i[paused failed].include?(Roman::ReaderAnalysis.new(book).status)
      return redirect_to analysis_book_path(book), status: :see_other,
                         alert: "L'analyse de ce livre est encore en cours : il ne peut pas être supprimé maintenant."
    end

    BookDeletion.call(book, admin: current_user)
    redirect_to books_path, status: :see_other, notice: "L'import de « #{book.title} » a été abandonné et le livre supprimé."
  rescue Roman::BookPurge::Refused => e
    redirect_to analysis_book_path(book), alert: e.message, status: :see_other
  end

  private

  # Retrouve le livre grâce à l'id présent dans l'URL.
  # Un admin voit tous les livres ; un lecteur ne voit que les livres visibles.
  def set_book
    scope = current_user.admin? ? Book : Book.visible_to(current_user)

    @book = scope.find(params[:id])
  end

  # Demande de suppression en attente pour ce livre
  def load_pending_deletion_request
    @pending_deletion_request = @book.deletion_requests.pending.includes(:user).first
  end

  def set_book_for_deletion
    @book = Book.find(params[:id])

    authorize @book, :destroy?
  end

  SORT_OPTIONS = %w[title_asc title_desc author_asc author_desc].freeze

  AUTHOR_UNKNOWN_FIRST = "CASE WHEN authors.first_name IS NULL AND authors.last_name = 'Auteur inconnu' THEN 1 ELSE 0 END ASC".freeze

  AUTHOR_FULL_NAME_SQL = "LOWER(TRIM(CONCAT_WS(' ', NULLIF(authors.first_name, ''), authors.last_name)))".freeze

  def normalized_sort(value)
    SORT_OPTIONS.include?(value.to_s) ? value.to_s : "title_asc"
  end

  def sort_books(scope, sort_key)
    case sort_key
    when "title_desc"
      scope.order(Arel.sql("LOWER(books.title) DESC"))
    when "author_asc"
      scope.joins(:author).order(
        Arel.sql("#{AUTHOR_UNKNOWN_FIRST}, #{AUTHOR_FULL_NAME_SQL} ASC, LOWER(books.title) ASC")
      )
    when "author_desc"
      scope.joins(:author).order(
        Arel.sql("#{AUTHOR_UNKNOWN_FIRST}, #{AUTHOR_FULL_NAME_SQL} DESC, LOWER(books.title) ASC")
      )
    else
      scope.order(Arel.sql("LOWER(books.title) ASC"))
    end
  end

  def book_params
    params.require(:book).permit(
      :title,
      :author_name,
      :publication_year,
      :page_number,
      :awards,
      :description,
      :new_genres,
      genre_ids: []
    )
  end

  def resolve_genres(genre_ids, raw_new_genres)
    genres = Genre.where(id: genre_ids).to_a

    raw_new_genres.to_s.split(",").map(&:squish).reject(&:blank?).each do |name|
      existing = Genre.where("LOWER(name) = ?", name.downcase).first

      genres << (existing || Genre.create!(name: name))
    end

    genres.uniq(&:id)
  end

  def mark_manual_provenance!(book, genres_changed: false)
    provenance = book.metadata.fetch("provenance", {}).dup
    marker = "admin:#{current_user.id}"

    provenance["title"] = marker if book.will_save_change_to_title?
    provenance["author"] = marker if book.will_save_change_to_author_id?
    provenance["publication_year"] = marker if book.will_save_change_to_publication_year?
    provenance["page_number"] = marker if book.will_save_change_to_page_number?
    provenance["awards"] = marker if book.will_save_change_to_awards?
    provenance["description"] = marker if book.will_save_change_to_description?
    provenance["genres"] = marker if genres_changed # le classificateur automatique ne les remplacera pas

    book.metadata = book.metadata.merge("provenance" => provenance)
  end
end
