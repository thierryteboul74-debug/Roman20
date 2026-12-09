require "test_helper"

# Demande de suppression d'un livre par un lecteur : POST /books/:book_id/deletion_requests
class DeletionRequestsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!(title: "Alice au pays des merveilles")
    @lea = User.create!(email: "lea-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @sam = User.create!(email: "sam-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @admin = User.create!(email: "admin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    # Léa est la lectrice qui a chargé le livre : seule elle peut en demander la suppression
    @book.update!(metadata: { "import" => { "by_user_id" => @lea.id } })
  end

  test "un lecteur demande la suppression d'un livre avec un motif" do
    sign_in @lea
    assert_difference -> { DeletionRequest.pending.count }, 1 do
      post book_deletion_requests_path(@book), params: { reason: "non_exploitable" }
    end
    assert_redirected_to book_path(@book)
    assert_equal "Ta demande de suppression a été envoyée à l'administrateur.", flash[:notice]

    request = DeletionRequest.last
    assert_equal @lea, request.user
    assert_equal @book, request.book
    assert_equal "non_exploitable", request.reason
  end

  test "sans motif de la liste, aucune demande n'est créée" do
    sign_in @lea
    assert_no_difference -> { DeletionRequest.count } do
      post book_deletion_requests_path(@book), params: { reason: "" }
      post book_deletion_requests_path(@book), params: { reason: "ennui" }
    end
    assert_equal "Choisis un motif dans la liste.", flash[:alert]
  end

  test "un lecteur qui n'a pas chargé le livre ne peut pas demander sa suppression" do
    sign_in @sam
    assert_no_difference -> { DeletionRequest.count } do
      post book_deletion_requests_path(@book), params: { reason: "other" }
    end
    assert_redirected_to root_path
  end

  test "une seule demande en attente par livre" do
    DeletionRequest.create!(user: @lea, book: @book, reason: "other")
    sign_in @lea
    assert_no_difference -> { DeletionRequest.count } do
      post book_deletion_requests_path(@book), params: { reason: "other" }
    end
    assert_equal "Une demande de suppression est déjà en cours pour ce livre.", flash[:alert]
  end

  test "un administrateur ne passe pas par une demande" do
    sign_in @admin
    assert_no_difference -> { DeletionRequest.count } do
      post book_deletion_requests_path(@book), params: { reason: "other" }
    end
    assert_redirected_to root_path
  end

  test "un visiteur non connecté est renvoyé vers la connexion" do
    post book_deletion_requests_path(@book), params: { reason: "other" }
    assert_redirected_to new_user_session_path
    assert_equal 0, DeletionRequest.count
  end

  test "la fiche montre le bouton, puis le bandeau une fois la demande faite" do
    sign_in @lea
    get book_path(@book)
    assert_response :success
    assert_select "summary.deletion-request__trash[aria-label=?]", "Demander la suppression"
    assert_select ".deletion-request-banner", count: 0

    DeletionRequest.create!(user: @lea, book: @book, reason: "other")
    get book_path(@book)
    assert_match "Suppression demandée", response.body
    assert_select ".deletion-request-banner", text: /Ta demande de suppression a été envoyée/

    sign_in @sam
    get book_path(@book)
    assert_select "summary.deletion-request__trash", count: 0
    assert_select ".deletion-request-banner", text: /Une demande de suppression est en cours/
  end

  test "l'administrateur garde son bouton et voit la demande en cours" do
    DeletionRequest.create!(user: @lea, book: @book, reason: "personal_document")
    sign_in @admin
    get book_path(@book)
    assert_select "a[href=?]", confirm_destroy_book_path(@book), text: /Supprimer définitivement/
    assert_select ".deletion-request-banner", text: /Demande de suppression en cours/
  end
end
