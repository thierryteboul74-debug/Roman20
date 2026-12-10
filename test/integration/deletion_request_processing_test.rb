require "test_helper"

# Traitement d'une demande de suppression par l'administrateur : voir, supprimer le livre ou refuser,
# avec les notifications envoyées aux lecteurs.
class DeletionRequestProcessingTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!(title: "Sapiens")
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @lea = User.create!(email: "lea-#{SecureRandom.hex(3)}@example.com", password: "password123")   # demande la suppression
    @sam = User.create!(email: "sam-#{SecureRandom.hex(3)}@example.com", password: "password123")   # a le livre
    @admin = User.create!(email: "admin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    @sam.users_books.create!(book: @book)
    @demande = DeletionRequest.create!(user: @lea, book: @book, reason: "personal_document")
  end

  test "l'administrateur ouvre la demande : fiche du livre, ce qui sera effacé, suppression et refus" do
    sign_in @admin
    get deletion_request_path(@demande)
    assert_response :success
    assert_select ".rds-lead", text: /#{Regexp.escape(@lea.email)}/
    assert_select ".rds-lead", text: /Document personnel/
    assert_select ".book-hero__title", text: "Sapiens"
    assert_match "Ce qui sera effacé", response.body
    assert_select "form[action=?] input[name=confirmation_title]", approve_deletion_request_path(@demande)
    assert_select "form[action=?]", refuse_deletion_request_path(@demande)
  end

  test "un lecteur ne peut ni ouvrir ni traiter une demande" do
    sign_in @sam
    get deletion_request_path(@demande)
    assert_redirected_to root_path
    post approve_deletion_request_path(@demande), params: { confirmation_title: "Sapiens" }
    assert_redirected_to root_path
    post refuse_deletion_request_path(@demande)
    assert_redirected_to root_path
    assert Book.exists?(@book.id)
    assert @demande.reload.pending?
  end

  test "supprimer avec un titre faux ne supprime rien" do
    sign_in @admin
    post approve_deletion_request_path(@demande), params: { confirmation_title: "Sapien" }
    assert_redirected_to deletion_request_path(@demande)
    assert Book.exists?(@book.id)
    assert @demande.reload.pending?
    assert_equal 0, Notification.count
  end

  test "supprimer le livre : lecteurs et demandeur prévenus, demande close" do
    sign_in @admin
    @admin.users_books.create!(book: @book) # l'administrateur l'a aussi : il n'est pas prévenu

    post approve_deletion_request_path(@demande), params: { confirmation_title: " Sapiens " }
    assert_redirected_to maintenance_path
    assert_not Book.exists?(@book.id)

    @demande.reload
    assert @demande.deleted?
    assert_nil @demande.book_id
    assert_equal @admin, @demande.processed_by
    assert_not_nil @demande.processed_at

    assert_equal [@lea.id, @sam.id].sort, Notification.book_deleted.pluck(:user_id).sort
    assert_equal ["Sapiens"], Notification.book_deleted.pluck(:book_title).uniq
    assert_equal 0, @admin.notifications.count

    get maintenance_path
    assert_select ".app-navbar__badge", count: 0
  end

  test "un traitement en cours bloque la suppression : personne n'est prévenu" do
    sign_in @admin
    CorpusVersion.start_ingestion!(book: @book, source_filename: "bis.pdf", source_sha256: SecureRandom.hex(32))
    post approve_deletion_request_path(@demande), params: { confirmation_title: "Sapiens" }
    assert_redirected_to deletion_request_path(@demande)
    assert Book.exists?(@book.id)
    assert @demande.reload.pending?
    assert_equal 0, Notification.count
  end

  test "refuser : le livre reste, le demandeur est prévenu, une nouvelle demande est possible" do
    sign_in @admin
    post refuse_deletion_request_path(@demande)
    assert_redirected_to maintenance_path
    assert Book.exists?(@book.id)

    @demande.reload
    assert @demande.refused?
    assert_equal @admin, @demande.processed_by

    notification = Notification.request_refused.sole
    assert_equal @lea, notification.user
    assert_equal "Sapiens", notification.book_title
    assert_equal 0, @sam.notifications.count

    assert DeletionRequest.new(user: @sam, book: @book, reason: "other").valid?
  end

  test "une demande déjà traitée n'est plus ouverte" do
    @demande.refuse!(@admin)
    sign_in @admin
    get deletion_request_path(@demande)
    assert_redirected_to maintenance_path
    post refuse_deletion_request_path(@demande)
    assert_redirected_to maintenance_path
    assert_equal 0, Notification.count
  end

  test "suppression directe par l'administrateur : lecteurs prévenus et demande close" do
    sign_in @admin
    delete book_path(@book), params: { confirmation_title: "Sapiens" }
    assert_redirected_to books_path
    assert_not Book.exists?(@book.id)
    assert @demande.reload.deleted?
    assert_equal [@lea.id, @sam.id].sort, Notification.book_deleted.pluck(:user_id).sort
  end

  test "la liste Maintenance mène à la page de la demande" do
    sign_in @admin
    get maintenance_path
    assert_select "a.maintenance-row[href=?]", deletion_request_path(@demande)
  end
end
