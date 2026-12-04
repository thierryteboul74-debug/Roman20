require "test_helper"

# Barre de navigation : onglets (dont Catalogue, Pipeline et Sandpit) et salutation avec le prénom.
class NavbarTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def sign_in_user(first_name: "Alice")
    sign_in User.create!(email: "nav-#{SecureRandom.hex(3)}@example.com", password: "password123",
                         first_name: first_name)
  end

  test "onglets : Catalogue actif sur le catalogue, Pipeline et Sandpit visibles" do
    sign_in_user
    get catalogue_books_path
    assert_select ".app-navbar__tab.is-active", text: "Catalogue"
    assert_select ".app-navbar__tab", text: "Pipeline"
    assert_select ".app-navbar__tab", text: "Sandpit"
    assert_select ".app-navbar__greeting", text: /Bonjour\s+Alice/
  end

  test "Bibliothèque active sur la bibliothèque" do
    sign_in_user
    get books_path
    assert_select ".app-navbar__tab.is-active", text: "Bibliothèque"
  end

  test "prénom non renseigné : « Bonjour » seul" do
    sign_in_user(first_name: nil)
    get books_path
    assert_select ".app-navbar__greeting", text: "Bonjour"
  end
end
