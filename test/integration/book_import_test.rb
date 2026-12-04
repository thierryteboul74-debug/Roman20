require "test_helper"

# Import d'un roman côté lecteur (books#new) : le bouton « Analyser le PDF » crée le livre et lance le
# pipeline complet ; la page d'analyse affiche une barre de progression, puis le résultat
# (faux client IA : aucun appel réel).
class BookImportTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @user = User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in @user
  end

  def upload(name = "le_tour_du_monde.pdf")
    Rack::Test::UploadedFile.new(tiny_pdf_path, "application/pdf", original_filename: name)
  end

  test "analyser le PDF : crée le livre, l'ajoute à la bibliothèque et lance le traitement complet" do
    get new_book_path
    assert_select "form[enctype='multipart/form-data']"

    assert_difference -> { Book.count } => 1, -> { @user.books.count } => 1 do
      post books_path, params: { book: { pdf: upload } }
    end
    book = Book.order(:id).last
    assert_equal "le tour du monde", book.title
    assert_equal Roman::PdfBookImport::UNKNOWN_AUTHOR, book.author.last_name
    assert_equal 3, book.page_number # pages du PDF
    assert_redirected_to analysis_book_path(book)
    job = enqueued_jobs.find { |j| j["job_class"] == "Roman::ProcessBookJob" }
    assert_equal [book.id, nil, "auto", false], job["arguments"].values_at(0, 2, 3, 4)
    # Fiche du livre recherchée EN PARALLÈLE du pipeline ; le livre est « en cours de traitement »
    enrich = enqueued_jobs.find { |j| j["job_class"] == "Roman::EnrichBookJob" }
    assert_equal [book.id], enrich["arguments"]
    assert book.importing?
    assert_equal({ "state" => "processing", "by_user_id" => @user.id, "enrichment" => "pending" },
                 book.metadata["import"].slice("state", "by_user_id", "enrichment"))
    assert_equal "filename", book.metadata.dig("provenance", "title")

    follow_redirect!
    assert_response :success
    assert_select "turbo-frame#book_analysis_progress[data-controller=frame-refresh]"
    assert_match "Lecture du roman", response.body
    assert_match "Recherche de la fiche du livre", response.body

    # Analyse en cours : barre en direct sur la page du livre et dans la navbar, sur toutes les pages
    get book_path(book)
    assert_select "turbo-frame#book_analysis_live[data-controller=frame-refresh] .analysis-progress__track"
    get catalogue_books_path
    assert_select "turbo-frame#nav_analyses[target=_top] a.nav-analysis[href='#{book_path(book)}']"
    get analyses_progress_books_path
    assert_select "turbo-frame#nav_analyses .nav-analysis", count: 1
  end

  test "catalogue : un livre en cours d'import n'apparaît que pour son importateur" do
    post books_path, params: { book: { pdf: upload } }
    book = Book.order(:id).last

    get catalogue_books_path
    assert_select ".card-title", text: book.title
    assert_select ".chip", text: "En cours de traitement"

    sign_out @user
    sign_in User.create!(email: "autre-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get catalogue_books_path
    assert_select ".card-title", text: book.title, count: 0
    get book_path(book)
    assert_response :not_found
  end

  test "progression puis résultat de l'analyse" do
    book = roman_book!
    @user.books << book
    Roman::Pipeline.process!(book: book, pdf_path: tiny_pdf_path, extraction_limit: 1)

    get analysis_progress_book_path(book)
    assert_response :success
    assert_select "turbo-frame#book_analysis_progress"
    assert_select ".analysis-step--current", text: /Personnages, lieux et relations/
    assert_select "[data-progress-finished]", count: 0

    get book_path(book) # analyse qui tourne : barre affichée
    assert_select "turbo-frame#book_analysis_live .analysis-live"

    travel(10.minutes) { assert_nothing_shown(book) } # analyse arrêtée (plus d'activité) : plus rien

    Roman::Pipeline.process!(book: book, pdf_path: tiny_pdf_path)
    get analysis_progress_book_path(book)
    assert_select "[data-progress-finished]"

    get book_path(book) # analyse terminée : plus rien
    assert_select "turbo-frame#book_analysis_live", count: 0
    assert_select "turbo-frame#nav_analyses", count: 0
    get analyses_progress_books_path
    assert_select "turbo-frame#nav_analyses [data-refresh-stop]"

    get analysis_book_path(book)
    assert_response :success
    assert_select "turbo-frame#book_analysis_progress", count: 0
    assert_select "h2", text: "Synopsis"
    assert_select "h2", text: "Chapitre par chapitre"
    assert_match "Discuter avec ce roman", response.body
  end

  test "PDF déjà analysé : aucun nouveau traitement, le livre existant est ajouté à la bibliothèque" do
    book = roman_book!
    Roman::Pipeline.process!(book: book, pdf_path: tiny_pdf_path)

    assert_no_difference -> { Book.count } do
      assert_no_enqueued_jobs(only: Roman::ProcessBookJob) { post books_path, params: { book: { pdf: upload } } }
    end
    assert_redirected_to analysis_book_path(book)
    assert_includes @user.books.reload, book
  end

  test "livre du catalogue sans PDF importé : aucun suivi" do
    book = roman_book!
    book.update_columns(created_at: 1.week.ago)
    @user.books << book
    get book_path(book)
    assert_response :success
    assert_select "turbo-frame#book_analysis_live", count: 0
    assert_select "turbo-frame#nav_analyses", count: 0
  end

  def assert_nothing_shown(book)
    get analysis_progress_book_path(book, variant: "live")
    assert_select ".analysis-live", count: 0
    assert_select "[data-refresh-stop]"
    get book_path(book)
    assert_select "turbo-frame#book_analysis_live", count: 0
    assert_select "turbo-frame#nav_analyses", count: 0
  end

  test "fichier qui n'est pas un PDF : message d'erreur" do
    file = Rack::Test::UploadedFile.new(StringIO.new("bonjour"), "text/plain", original_filename: "notes.txt")
    assert_no_difference -> { Book.count } do
      post books_path, params: { book: { pdf: file } }
    end
    assert_response :unprocessable_entity
    assert_match "Choisis un fichier PDF", response.body
  end
end
