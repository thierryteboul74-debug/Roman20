require "test_helper"

# Suppression définitive d'un livre : réservée aux administrateurs, précédée d'avertissements et du titre retapé.
class BookDeletionTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!(title: "Sapiens")
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
  end

  def sign_in_user(admin:)
    user = User.create!(email: "del-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: admin)
    sign_in user
    user
  end

  test "un lecteur ne voit pas le bouton et ne peut ni ouvrir la confirmation ni supprimer" do
    sign_in_user(admin: false)
    get book_path(@book)
    assert_response :success
    assert_no_match "Supprimer", response.body

    get confirm_destroy_book_path(@book)
    assert_redirected_to root_path
    delete book_path(@book), params: { confirmation_title: "Sapiens" }
    assert_redirected_to root_path
    assert Book.exists?(@book.id)
  end

  test "un lecteur ne peut plus supprimer un livre sans corpus du Catalogue (faille corrigée)" do
    sign_in_user(admin: false)
    seeded = roman_book!(title: "Livre du catalogue")
    delete book_path(seeded)
    assert Book.exists?(seeded.id)
  end

  test "admin : avertissements, puis suppression seulement avec le titre exact" do
    sign_in_user(admin: true)
    get book_path(@book)
    assert_select "a[href=?]", confirm_destroy_book_path(@book), text: /Supprimer définitivement/

    get confirm_destroy_book_path(@book)
    assert_response :success
    assert_match "irréversible", response.body
    assert_match "pour tous les lecteurs", response.body
    assert_match "Supprimer n'est pas retirer", response.body
    assert_select "input[name=confirmation_title]"

    delete book_path(@book), params: { confirmation_title: "Sapien" }
    assert_redirected_to confirm_destroy_book_path(@book)
    assert Book.exists?(@book.id)

    delete book_path(@book), params: { confirmation_title: " Sapiens " }
    assert_redirected_to books_path
    assert_equal "« Sapiens » a été supprimé définitivement.", flash[:notice]
    assert_not Book.exists?(@book.id)
  end

  test "admin : un import en cours bloque la suppression" do
    sign_in_user(admin: true)
    CorpusVersion.start_ingestion!(book: @book, source_filename: "bis.pdf", source_sha256: SecureRandom.hex(32))
    get confirm_destroy_book_path(@book)
    assert_match "Un traitement est en cours", response.body
    assert_select "input[name=confirmation_title]", count: 0

    delete book_path(@book), params: { confirmation_title: "Sapiens" }
    assert_redirected_to confirm_destroy_book_path(@book)
    assert Book.exists?(@book.id)
  end
end
