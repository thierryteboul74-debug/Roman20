require "test_helper"

# Notifications du lecteur : onglet avec rond (non lues), page, marquage comme lu.
class NotificationsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @lea = User.create!(email: "lea-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @sam = User.create!(email: "sam-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in @lea
  end

  def notify(user, kind, title: "Sapiens", author: "Yuval Noah Harari")
    Notification.create!(user: user, kind: kind, book_title: title, book_author: author)
  end

  test "le rond de l'onglet compte les notifications non lues" do
    notify(@lea, "book_deleted")
    notify(@lea, "request_refused")
    notify(@sam, "book_deleted") # celle d'un autre lecteur ne compte pas
    get books_path
    assert_select ".app-navbar__tab--notifications", text: /Notifications/
    assert_select ".app-navbar__tab--notifications .app-navbar__badge", text: "2"
  end

  test "aucune notification : pas de rond, message vide" do
    get notifications_path
    assert_response :success
    assert_select ".app-navbar__tab--notifications.is-active"
    assert_select ".app-navbar__badge", count: 0
    assert_select ".empty-state", text: /Aucune notification/
  end

  test "la page montre les deux sortes de notification, les plus récentes d'abord" do
    ancienne = notify(@lea, "book_deleted", title: "Alice au pays des merveilles", author: "Lewis Carroll")
    ancienne.update!(created_at: 2.days.ago)
    notify(@lea, "request_refused")
    get notifications_path
    assert_response :success
    assert_select ".notification", count: 2
    assert_select ".notification:first-child", text: /Ta demande de suppression du livre « Sapiens », Yuval Noah Harari a été refusée/
    assert_select ".notification:last-child", text: /Le livre « Alice au pays des merveilles », Lewis Carroll a été supprimé du Catalogue/
  end

  test "les nouvelles sont mises en avant, puis tout est lu : le rond disparaît" do
    notify(@lea, "book_deleted")
    get notifications_path
    assert_select ".notification.is-unread", count: 1
    assert_equal 0, @lea.notifications.unread.count

    get notifications_path
    assert_select ".notification.is-unread", count: 0
    get books_path
    assert_select ".app-navbar__badge", count: 0
  end

  test "un lecteur ne voit pas les notifications d'un autre" do
    notify(@sam, "book_deleted", title: "Livre de Sam")
    get notifications_path
    assert_select ".notification", count: 0
    assert_no_match "Livre de Sam", response.body
    assert @sam.notifications.unread.exists?
  end

  test "non connecté : renvoyé vers la connexion" do
    sign_out @lea
    get notifications_path
    assert_redirected_to new_user_session_path
  end
end
