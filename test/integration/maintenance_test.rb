require "test_helper"

# Page Maintenance (administrateur) : liste des demandes de suppression en attente, et rond de comptage dans la navbar.
class MaintenanceTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!(title: "Alice au pays des merveilles")
    @lea = User.create!(email: "lea-#{SecureRandom.hex(3)}@example.com", password: "password123",
                        first_name: "Léa", last_name: "Martin")
    @admin = User.create!(email: "admin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
  end

  test "l'administrateur voit la demande : nom, mail, livre, auteur" do
    DeletionRequest.create!(user: @lea, book: @book, reason: "non_exploitable")
    sign_in @admin
    get maintenance_path
    assert_response :success
    assert_select ".maintenance-row", count: 1
    assert_select ".maintenance-row", text: /Léa Martin/
    assert_select ".maintenance-row", text: /#{Regexp.escape(@lea.email)}/
    assert_select ".maintenance-row", text: /a demandé la suppression du livre/
    assert_select ".maintenance-row", text: /Alice au pays des merveilles/
    assert_select ".maintenance-row", text: /Livre non exploitable/
  end

  test "un lecteur sans nom : on affiche son mail seul" do
    anonyme = User.create!(email: "anonyme-#{SecureRandom.hex(3)}@example.com", password: "password123")
    DeletionRequest.create!(user: anonyme, book: @book, reason: "other")
    sign_in @admin
    get maintenance_path
    assert_select ".maintenance-row strong", text: anonyme.email
  end

  test "le rond de la navbar compte les demandes en attente, et seulement elles" do
    DeletionRequest.create!(user: @lea, book: @book, reason: "other")
    refused = DeletionRequest.create!(user: @lea, book: roman_book!(title: "Sapiens"), reason: "other")
    refused.refuse!(@admin)
    sign_in @admin
    get maintenance_path
    assert_select ".app-navbar__tab--maintenance.is-active"
    assert_select ".app-navbar__badge", text: "1"
  end

  test "aucune demande : pas de rond, message vide" do
    sign_in @admin
    get maintenance_path
    assert_response :success
    assert_select ".app-navbar__tab--maintenance", text: /Maintenance/
    assert_select ".app-navbar__badge", count: 0
    assert_select ".empty-state", text: /Aucune demande/
  end

  test "un lecteur n'a ni l'onglet ni la page" do
    sign_in @lea
    get books_path
    assert_select ".app-navbar__tab--maintenance", count: 0
    get maintenance_path
    assert_redirected_to root_path
  end
end
