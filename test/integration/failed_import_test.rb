require "test_helper"

# Import qui n'aboutit pas (PDF scanné) : la page d'analyse explique pourquoi, ne propose pas une reprise
# vouée à l'échec, et permet à l'importateur (ou à l'administrateur) d'abandonner l'import.
class FailedImportTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @importer = user!
    @book = roman_book!(title: "Martine à la ferme")
    @book.update!(metadata: { "import" => { "state" => "processing", "by_user_id" => @importer.id } })
    @importer.books << @book
    @scan = TinyPdf.write(Rails.root.join("tmp/roman_scan_#{SecureRandom.hex(4)}.pdf").to_s, [[], []])
  end

  teardown { File.delete(@scan) if File.exist?(@scan) }

  def user!(admin: false)
    User.create!(email: "imp-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: admin)
  end

  def fail_import!
    blob = ActiveStorage::Blob.create_and_upload!(io: File.open(@scan), filename: "scan.pdf")
    Roman::ProcessBookJob.perform_now(@book.id, blob.id) # ne lève pas : l'échec est enregistré
  end

  test "PDF scanné : message clair, pas de reprise, l'importateur abandonne l'import" do
    fail_import!
    sign_in @importer

    get analysis_book_path(@book)
    assert_response :success
    assert_match "probablement un scan", response.body
    assert_no_match "Reprendre l'analyse", response.body
    assert_select "form[action=?] button", discard_import_book_path(@book), text: /Abandonner cet import/

    delete discard_import_book_path(@book)
    assert_redirected_to books_path
    assert_equal "L'import de « Martine à la ferme » a été abandonné et le livre supprimé.", flash[:notice]
    assert_not Book.exists?(@book.id)
  end

  test "un autre lecteur ne peut pas abandonner l'import ; l'administrateur le peut" do
    fail_import!
    sign_in user!
    delete discard_import_book_path(@book)
    assert Book.exists?(@book.id)

    sign_in user!(admin: true)
    delete discard_import_book_path(@book)
    assert_redirected_to books_path
    assert_not Book.exists?(@book.id)
  end

  test "un import qui tourne encore ne peut pas être abandonné" do
    CorpusVersion.start_ingestion!(book: @book, source_filename: "scan.pdf", source_sha256: SecureRandom.hex(32))
    sign_in @importer

    get analysis_book_path(@book)
    assert_select "form[action=?]", discard_import_book_path(@book), count: 0
    delete discard_import_book_path(@book)
    assert_redirected_to analysis_book_path(@book)
    assert Book.exists?(@book.id)
  end

  test "un livre déjà au Catalogue ne s'abandonne pas : seule la suppression administrateur s'applique" do
    @book.update!(metadata: { "import" => { "state" => "ready", "by_user_id" => @importer.id } })
    sign_in @importer
    delete discard_import_book_path(@book)
    assert Book.exists?(@book.id)
  end
end
