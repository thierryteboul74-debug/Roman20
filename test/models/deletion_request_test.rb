require "test_helper"

class DeletionRequestTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!(title: "Alice au pays des merveilles")
    @reader = User.create!(email: "lea-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @admin = User.create!(email: "admin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
  end

  test "la demande copie le titre et l'auteur du livre" do
    request = DeletionRequest.create!(user: @reader, book: @book, reason: "non_exploitable")
    assert_equal "Alice au pays des merveilles", request.book_title
    assert_equal "Verne", request.book_author
    assert request.pending?
  end

  test "une seule demande en attente par livre" do
    DeletionRequest.create!(user: @reader, book: @book, reason: "other")
    other = User.create!(email: "sam-#{SecureRandom.hex(3)}@example.com", password: "password123")
    second = DeletionRequest.new(user: other, book: @book, reason: "other")
    assert_not second.valid?
    assert_includes second.errors.full_messages, "Une demande de suppression est déjà en cours pour ce livre."
  end

  test "un livre dont la demande a été refusée peut être redemandé" do
    DeletionRequest.create!(user: @reader, book: @book, reason: "other").refuse!(@admin)
    assert DeletionRequest.new(user: @reader, book: @book, reason: "other").valid?
  end

  test "le motif doit venir de la liste" do
    assert_not DeletionRequest.new(user: @reader, book: @book, reason: "ennui").valid?
  end

  test "la demande survit à la suppression du livre" do
    request = DeletionRequest.create!(user: @reader, book: @book, reason: "personal_document")
    @book.destroy!
    request.reload
    assert_nil request.book_id
    assert_equal "Alice au pays des merveilles", request.book_title
  end
end

