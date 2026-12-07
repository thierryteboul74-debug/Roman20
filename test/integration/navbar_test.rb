require "test_helper"

# Barre de navigation : onglets (dont Catalogue et Pipeline, réservé aux administrateurs) et salutation avec le prénom.
class NavbarTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def sign_in_user(first_name: "Alice", admin: false)
    sign_in User.create!(email: "nav-#{SecureRandom.hex(3)}@example.com", password: "password123",
                         first_name: first_name, admin: admin)
  end

  test "onglets : Bibliothèque active sur le catalogue (plus d'onglet Catalogue), Pipeline pour un administrateur" do
    sign_in_user(admin: true)
    get catalogue_books_path
    assert_select ".app-navbar__tab.is-active", text: /\ABibliothèque/
    assert_select ".app-navbar__tab", text: "Catalogue", count: 0
    assert_select ".app-navbar__tab", text: "Pipeline"
    assert_select ".app-navbar__tab", text: "Sandpit", count: 0
    assert_select ".app-navbar__greeting", text: /Bonjour\s+Alice/
  end

  test "lecteur : pas d'onglet Pipeline" do
    sign_in_user
    get books_path
    assert_select ".app-navbar__tab", text: "Pipeline", count: 0
  end

  test "Bibliothèque active sur la bibliothèque" do
    sign_in_user
    get books_path
    assert_select ".app-navbar__tab.is-active", text: /\ABibliothèque\s+0\z/ # libellé + nombre de livres
    assert_select ".app-navbar__tab.is-active #library_count", text: "0"
  end

  test "prénom non renseigné : « Bonjour » seul" do
    sign_in_user(first_name: nil)
    get books_path
    assert_select ".app-navbar__greeting", text: "Bonjour"
  end
end
