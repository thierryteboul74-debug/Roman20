require "test_helper"

# Chargement manuel d'une image de couverture depuis la fiche d'un livre.
class BookCoverTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  JPEG_PATH = Rails.root.join("test/fixtures/files/cover_320x420.jpg").freeze

  setup do
    @user = User.create!(email: "lecteur-cover-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @book = roman_book!(title: "The Two Towers")
  end

  test "sans session : redirection vers la connexion" do
    patch cover_book_path(@book), params: { book: { cover: fixture_file_upload(JPEG_PATH, "image/jpeg") } }
    assert_redirected_to new_user_session_path
  end

  test "la fiche affiche l'icône de chargement et met à jour la couverture" do
    sign_in @user
    get book_path(@book)
    assert_response :success
    assert_select ".book-hero__cover--empty"
    assert_select "form[action=?] label.book-hero__cover-upload input[type=file]", cover_book_path(@book)

    patch cover_book_path(@book), params: { book: { cover: fixture_file_upload(JPEG_PATH, "image/jpeg") } }
    assert_redirected_to book_path(@book)
    follow_redirect!
    assert_response :success
    assert_select ".book-hero__cover[src=?]", @book.reload.image
    assert @book.custom_cover.attached?
    assert_equal "covers", @book.custom_cover.blob.service_name
  end

  test "fichier invalide : message d'erreur et couverture inchangée" do
    sign_in @user
    bad_file = Rack::Test::UploadedFile.new(Rails.root.join("Gemfile"), "text/plain")
    patch cover_book_path(@book), params: { book: { cover: bad_file } }
    assert_redirected_to book_path(@book)
    assert_match(/Format d'image non reconnu/, flash[:alert])
    assert_nil @book.reload.image
    refute @book.custom_cover.attached?
  end

  test "livre en cours d'import d'un autre utilisateur : introuvable" do
    other = User.create!(email: "importer-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @book.update!(metadata: { "import" => { "state" => "processing", "by_user_id" => other.id } })

    sign_in @user
    patch cover_book_path(@book), params: { book: { cover: fixture_file_upload(JPEG_PATH, "image/jpeg") } }
    assert_response :not_found
  end
end
