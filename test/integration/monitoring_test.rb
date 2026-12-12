require "test_helper"

# Page Suivi (administrateur) : activité des comptes depuis leur création (Roman::UsageReport), fiche d'usage d'un compte.
class MonitoringTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @admin = User.create!(email: "admin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true,
                          created_at: Time.zone.parse("2026-11-01 10:00"))
    @book = roman_book!(title: "Le Tour du monde")
    @graph, data = finalized_graph!(@book)
    @fogg = data[:fogg]

    # Léa : inscrite le 11/12 à 15h (Paris), ajoute un livre, pose une question et ouvre une conversation What If
    # le jour même, puis revient le 13/12 dans l'Explorer.
    travel_to Time.zone.parse("2026-12-11 14:00 UTC") do
      @lea = User.create!(email: "lea-#{SecureRandom.hex(3)}@example.com", password: "password123",
                          first_name: "Léa", last_name: "Martin")
      UsersBook.create!(user: @lea, book: @book)
      chat = Chat.create!(user: @lea, book: @book, mode: "discussion", title: "Pourquoi le pari ?")
      chat.messages.create!(role: "user", content: "Pourquoi Fogg accepte-t-il le pari ?")
      chat.messages.create!(role: "assistant", content: "Parce que…")
      what_if = Chat.create!(user: @lea, book: @book, mode: "alternative")
      what_if.messages.create!(role: "user", content: "Et si Fogg avait manqué son train ?")
    end
    travel_to Time.zone.parse("2026-12-13 09:30 UTC") do
      ExplorationEvent.create!(user: @lea, book: @book, graph_version: @graph, kind: "entity_opened", entity: @fogg)
    end
    # Paul : inscrit le 13/12, aucune action
    travel_to Time.zone.parse("2026-12-13 10:00 UTC") do
      @paul = User.create!(email: "paul-#{SecureRandom.hex(3)}@example.com", password: "password123")
    end
  end

  test "un lecteur n'a pas accès au Suivi ni à l'onglet" do
    sign_in @lea
    get monitoring_index_path
    assert_redirected_to root_path
    get monitoring_path(@paul)
    assert_redirected_to root_path
    get root_path
    assert_select "a[href='#{monitoring_index_path}']", count: 0
  end

  test "l'administrateur voit l'onglet, les chiffres clés et l'entonnoir" do
    travel_to Time.zone.parse("2026-12-14 08:00 UTC") do
      sign_in @admin
      get monitoring_index_path(period: "7")
      assert_response :success
      assert_select ".app-navbar__tab.is-active", text: /Suivi/
      stat = ->(label) { css_select(".monitoring-stat").find { |s| s.text.include?(label) }.at_css(".monitoring-stat__value").text.strip }
      assert_equal "2", stat.("comptes créés")      # Léa et Paul (l'admin date de novembre)
      assert_equal "1", stat.("comptes actifs")     # Léa seulement
      assert_equal "1", stat.("revenus un autre jour")
      assert_equal "1", stat.("questions au Chat")
      assert_equal "1", stat.("messages What If")
      assert_equal "1", stat.("actions dans l'Explorer")
      assert_select ".monitoring-funnel__step", text: /Inscrits\s*2/
      assert_select ".monitoring-funnel__step", text: /Ont ajouté un livre\s*1/
      assert_select ".monitoring-funnel__step", text: /Sont revenus un autre jour\s*1/
    end
  end

  test "le tableau des comptes : les plus récents d'abord, usage et retour" do
    travel_to Time.zone.parse("2026-12-14 08:00 UTC") do
      sign_in @admin
      get monitoring_index_path(period: "all")
      rows = css_select(".monitoring-users tbody tr")
      assert_equal [@paul, @lea, @admin].map(&:email), rows.map { |row| row.at_css(".monitoring-users__email").text }
      lea = rows[1].css("td").map { |td| td.text.squish }
      assert_includes lea[0], "Léa Martin"
      assert_equal "11/12/26 15:00", lea[1] # heure de Paris
      assert_equal %w[1 1 1 1 2], lea[2..6] # bibliothèque, Chat, What If, Explorer, jours actifs
      assert_equal "13/12 10:30", lea[7]
      assert_equal "Oui", lea[8]
      paul = rows[0].css("td").map { |td| td.text.squish }
      assert_equal ["Aucune", "Non"], paul[7..8]
    end
  end

  test "la période filtre les compteurs, une période inconnue revient à 30 jours" do
    travel_to Time.zone.parse("2026-12-13 08:00 UTC") do
      sign_in @admin
      get monitoring_index_path(period: "7")
      # « 7 jours » le 13/12 : du 07/12 au 13/12, l'activité de Léa est dedans
      assert_select ".monitoring-days tbody tr", count: 7
      get monitoring_index_path(period: "n'importe quoi")
      assert_select ".monitoring-periods .btn-primary", text: "30 jours"
    end
  end

  test "la fiche d'un compte : synthèse, bibliothèque, conversations, Explorer, chronologie avec les questions" do
    sign_in @admin
    get monitoring_path(@lea)
    assert_response :success
    assert_select "h1", text: /Léa Martin/
    assert_select ".page-lead", text: /Compte créé le vendredi 11\/12\/2026\s+à 15:00/
    assert_select ".monitoring-stat", text: /2\s*jours actifs\s*revenu après l'inscription/
    assert_select ".monitoring-books .pipeline-row__title", text: "Le Tour du monde"
    assert_select ".monitoring-table tbody tr", count: 2
    assert_select ".monitoring-table td", text: "What If"
    assert_select ".monitoring-funnel__step", text: /Fiches ouvertes\s*1/
    assert_select ".chip", text: /Phileas Fogg · 1/
    # Chronologie : texte complet des questions, regroupée par jour, la plus récente d'abord
    assert_select ".monitoring-timeline__quote", text: "Pourquoi Fogg accepte-t-il le pari ?"
    assert_select ".monitoring-timeline__quote", text: "Et si Fogg avait manqué son train ?"
    assert_select ".monitoring-timeline__body", text: /a posé une question dans What If/
    days = css_select(".monitoring-subtitle").map(&:text).grep(/2026/)
    assert_equal ["Dimanche 13/12/2026", "Vendredi 11/12/2026"], days
    assert_select ".monitoring-timeline__body", text: /a ouvert la fiche « Phileas Fogg » dans l'Explorer/
  end

  test "la fiche d'un compte sans activité" do
    sign_in @admin
    get monitoring_path(@paul)
    assert_response :success
    assert_select ".page-lead", text: /dernière action : Aucune/
    assert_select ".monitoring-section__empty", text: "Aucune action enregistrée depuis la création du compte."
  end
end
