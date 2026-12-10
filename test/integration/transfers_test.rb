require "test_helper"

# Page Transferts (administrateur) : export d'un livre traité, import d'un export en arrière-plan (aucun appel IA),
# volume de la base face à son plafond.
class TransfersTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @admin = User.create!(email: "admin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    @reader = User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @file = Rails.root.join("tmp/roman_transfer_#{SecureRandom.hex(4)}.roman.json.gz").to_s
  end

  teardown { FileUtils.rm_f(@file) }

  def export_file(name = "tour.roman.json.gz") = Rack::Test::UploadedFile.new(@file, "application/gzip", original_filename: name)
  def last_upload = Roman::Transfer::Upload.all.first

  test "réservé aux administrateurs : un lecteur est renvoyé, et n'a pas l'onglet" do
    sign_in @reader
    get transfers_path
    assert_redirected_to root_path
    get export_transfers_path(book_id: @book.id)
    assert_redirected_to root_path
    Roman::Transfer::Exporter.call(book: @book, path: @file)
    assert_no_enqueued_jobs { post transfers_path, params: { file: export_file } }
    assert_redirected_to root_path
    assert_empty Roman::Transfer::Upload.all

    get books_path
    assert_select "a[href=?]", transfers_path, count: 0
  end

  test "l'administrateur voit le volume de la base et les livres, avec l'onglet Transferts" do
    sign_in @admin
    get transfers_path
    assert_response :success
    assert_select ".app-navbar__tab.is-active", text: /Transferts/
    assert_select ".pipeline-budget__label", text: /utilisés sur 1 Go de base/
    assert_select ".pipeline-row__title", text: @book.title
    assert_select ".pipeline-row__meta", text: /en service/
    assert_select "a[href=?]", export_transfers_path(book_id: @book.id)
    assert_select "a[href=?]", confirm_destroy_book_path(@book)
    assert_select "#transfer_imports[data-controller]", count: 0
  end

  test "exporter : télécharge le fichier d'export du livre (format 2)" do
    sign_in @admin
    get export_transfers_path(book_id: @book.id)
    assert_response :success
    assert_equal "application/gzip", response.media_type
    assert_match(/filename="#{Regexp.escape(Roman::Transfer.filename(@book))}"/, response.headers["Content-Disposition"])
    data = JSON.parse(Zlib.gunzip(response.body))
    assert_equal [Roman::Transfer::FORMAT, Roman::Transfer::FORMAT_VERSION], data.values_at("format", "format_version")
    assert_equal @book.title, data.dig("book", "attributes", "title")
  end

  test "importer : fichier reçu, import en arrière-plan, le livre supprimé revient tel quel" do
    sign_in @admin
    get export_transfers_path(book_id: @book.id)
    File.binwrite(@file, response.body)
    entities = @book.active_graph_version.entities.count
    Roman::BookPurge.call(@book)

    assert_enqueued_with(job: Roman::ImportBookJob) { post transfers_path, params: { file: export_file } }
    assert_redirected_to transfers_path
    follow_redirect!
    assert_select "#transfer_imports[data-controller='frame-refresh']"
    assert_select "#transfer_imports .pipeline-status", text: "En attente"

    calls_before = @fake_ai.calls.dup
    perform_enqueued_jobs
    assert_equal calls_before, @fake_ai.calls, "aucun appel IA"
    book = Book.find_by!(title: @book.title)
    assert_equal "finalized", book.active_graph_version.status
    assert_equal entities, book.active_graph_version.entities.count
    upload = last_upload
    assert_equal ["imported", book], [upload.state, upload.book]
    assert_match(/Import complet/, upload.message)
    assert_not upload.file_present?, "le fichier d'un import abouti est effacé, la ligne reste"

    get imports_transfers_path
    assert_select "[data-progress-finished]"
    assert_select ".pipeline-status", text: "Importé"
    assert_select "a[href=?]", book_path(book)
  end

  test "un livre déjà à jour : signalé comme tel, ce n'est pas un échec" do
    sign_in @admin
    Roman::Transfer::Exporter.call(book: @book, path: @file)
    post transfers_path, params: { file: export_file }
    assert_no_difference -> { CorpusVersion.count } do
      perform_enqueued_jobs
    end
    assert_equal "up_to_date", last_upload.state
    get transfers_path
    assert_select "#transfer_imports .pipeline-status", text: "Déjà à jour"
  end

  test "un fichier qui n'est pas un export est refusé dès le dépôt" do
    sign_in @admin
    pdf = Rack::Test::UploadedFile.new(tiny_pdf_path, "application/pdf", original_filename: "roman.pdf")
    assert_no_enqueued_jobs { post transfers_path, params: { file: pdf } }
    assert_redirected_to transfers_path
    assert_match(/\.roman\.json\.gz/, flash[:alert])
    assert_empty Roman::Transfer::Upload.all
  end

  test "un import en échec garde son fichier : il peut être réessayé, puis retiré" do
    sign_in @admin
    Zlib::GzipWriter.open(@file) { |gz| gz.write(JSON.generate("format" => "autre chose")) }
    post transfers_path, params: { file: export_file("autre.roman.json.gz") }
    perform_enqueued_jobs
    upload = last_upload
    assert_equal "failed", upload.state
    assert_match(/fichier non reconnu/, upload.message)
    assert upload.file_present?

    get transfers_path
    assert_select "form[action=?]", retry_transfer_path(upload)
    assert_enqueued_with(job: Roman::ImportBookJob, args: [upload.id]) { post retry_transfer_path(upload) }
    assert_equal "queued", last_upload.state
    perform_enqueued_jobs
    assert_equal "failed", last_upload.state

    delete transfer_path(upload)
    assert_redirected_to transfers_path
    assert_empty Roman::Transfer::Upload.all
    assert_not ActiveStorage::Blob.exists?(upload.id)
  end
end
