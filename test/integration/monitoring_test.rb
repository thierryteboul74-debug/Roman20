require "test_helper"

# Page Suivi (administrateur) : activité des comptes depuis leur création (Roman::UsageReport), en onglets ;
# chaque chiffre mène au détail (comptes filtrés, jour, questions, chronologie d'un compte).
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
      @chat = Chat.create!(user: @lea, book: @book, mode: "discussion", title: "Pourquoi le pari ?")
      @chat.messages.create!(role: "user", content: "Pourquoi Fogg accepte-t-il le pari ?")
      @chat.messages.create!(role: "assistant", content: "Parce que…")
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

  test "tableau de bord : onglets, chiffres clés qui mènent au détail, entonnoir" do
    travel_to Time.zone.parse("2026-12-14 08:00 UTC") do
      sign_in @admin
      get monitoring_index_path(period: "7")
      assert_response :success
      assert_select ".app-navbar__tab.is-active", text: /Suivi/
      assert_select ".monitoring-tab", count: 6
      assert_select ".monitoring-tab.is-active", text: /Tableau de bord/
      stat = ->(label) { css_select(".monitoring-stat").find { |s| s.text.include?(label) } }
      assert_equal "2", stat.("comptes créés").at_css(".monitoring-stat__value").text.strip # Léa et Paul
      assert_equal "1", stat.("comptes actifs").at_css(".monitoring-stat__value").text.strip
      assert_equal "1", stat.("revenus un autre jour").at_css(".monitoring-stat__value").text.strip
      assert_equal monitoring_index_path(tab: "accounts", period: "7", filter: "returning"), stat.("revenus un autre jour")["href"]
      assert_equal monitoring_index_path(tab: "questions", period: "7", module: "what_if"), stat.("messages What If")["href"]
      assert_select ".monitoring-funnel__step", text: /Inscrits\s*2/
      assert_select "a.monitoring-funnel__step[href='#{monitoring_index_path(tab: 'accounts', period: '7', filter: 'created_with_book')}']",
                    text: /Ont ajouté un livre\s*1/
      # Barres des jours : un clic ouvre la journée
      assert_select ".monitoring-spark__day[href='#{monitoring_index_path(tab: 'activity', period: '7', day: '2026-12-13')}']"
    end
  end

  test "comptes : filtre, usage et retour, les plus récents d'abord" do
    travel_to Time.zone.parse("2026-12-14 08:00 UTC") do
      sign_in @admin
      get monitoring_index_path(tab: "accounts", period: "all")
      rows = css_select(".monitoring-users tbody tr")
      assert_equal [@paul, @lea, @admin].map(&:email), rows.map { |row| row.at_css(".monitoring-users__email").text }
      lea = rows[1].css("td").map { |td| td.text.squish }
      assert_includes lea[0], "Léa Martin"
      assert_equal "11/12/26 15:00", lea[1] # heure de Paris
      assert_equal %w[1 1 1 1 2], lea[2..6] # bibliothèque, Chat, What If, Explorer, jours actifs
      assert_equal ["13/12 10:30", "Oui"], lea[7..8]
      assert_equal ["Aucune", "Non"], rows[0].css("td").map { |td| td.text.squish }[7..8]

      get monitoring_index_path(tab: "accounts", period: "all", filter: "returning")
      assert_select ".monitoring-users tbody tr", count: 1
      assert_select ".monitoring-users__email", text: @lea.email
      get monitoring_index_path(tab: "accounts", period: "7", filter: "inactive")
      assert_equal [@paul.email, @admin.email], css_select(".monitoring-users__email").map(&:text)
    end
  end

  test "activité : jour par jour, puis le détail d'un jour avec chaque compte" do
    travel_to Time.zone.parse("2026-12-13 20:00 UTC") do
      sign_in @admin
      get monitoring_index_path(tab: "activity", period: "7")
      assert_select ".monitoring-days tbody tr", count: 7
      get monitoring_index_path(tab: "activity", period: "7", day: "2026-12-11")
      assert_select ".monitoring-subtitle", text: /\AVendredi 11\/12\/2026 · 6 actions\z/
      assert_select ".monitoring-timeline__body", text: /Léa Martin\s+a créé son compte/
      assert_select ".monitoring-timeline__quote", text: "Pourquoi Fogg accepte-t-il le pari ?"
      assert_select ".monitoring-timeline__body", text: /Paul|paul-/, count: 0 # inscrit le 13
    end
  end

  test "questions : filtres par module et par livre, la question mène à la conversation dans la fiche" do
    sign_in @admin
    get monitoring_index_path(tab: "questions", period: "all", module: "what_if")
    assert_select ".monitoring-questions__item", count: 1
    assert_select ".monitoring-timeline__quote", text: "Et si Fogg avait manqué son train ?"
    get monitoring_index_path(tab: "questions", period: "all", book_id: @book.id)
    assert_select ".monitoring-questions__item", count: 2
    assert_select ".monitoring-active-filter", text: /Le Tour du monde/
    assert_select "a[href='#{monitoring_path(@lea, tab: 'timeline', chat_id: @chat.id)}']"
  end

  test "livres et Explorer" do
    sign_in @admin
    get monitoring_index_path(tab: "books", period: "all")
    cells = css_select(".monitoring-table tbody tr").first.css("td").map { |td| td.text.squish }
    assert_includes cells[0], "Le Tour du monde"
    assert_equal %w[1 1 1 1 1], cells[1..5]
    get monitoring_index_path(tab: "explorer", period: "all")
    assert_select ".monitoring-funnel__step", text: /Fiches ouvertes\s*1/
    assert_select ".chip", text: /Phileas Fogg · 1/
    assert_select ".monitoring-list__row", text: /Léa Martin\s*1 action/
  end

  test "fiche d'un compte : synthèse, conversations, chronologie filtrée" do
    sign_in @admin
    get monitoring_path(@lea)
    assert_response :success
    assert_select ".monitoring-tab", count: 3
    assert_select "h1", text: /Léa Martin/
    assert_select ".page-lead", text: /Compte créé le vendredi 11\/12\/2026\s+à 15:00/
    assert_select ".monitoring-stat", text: /2\s*jours actifs\s*revenu après l'inscription/
    assert_select ".monitoring-books .pipeline-row__title", text: "Le Tour du monde"
    assert_select "a.monitoring-chip--link[href='#{monitoring_path(@lea, tab: 'timeline', day: '2026-12-13')}']"

    get monitoring_path(@lea, tab: "conversations")
    assert_select ".monitoring-table tbody tr", count: 2
    assert_select "a[href='#{monitoring_path(@lea, tab: 'timeline', chat_id: @chat.id)}']", text: "Pourquoi le pari ?"

    get monitoring_path(@lea, tab: "timeline")
    assert_select ".monitoring-timeline__quote", count: 2
    assert_equal ["Dimanche 13/12/2026 · 1 action", "Vendredi 11/12/2026 · 6 actions"],
                 css_select(".monitoring-subtitle").map(&:text)
    assert_select ".monitoring-timeline__body", text: /a créé son compte/

    get monitoring_path(@lea, tab: "timeline", chat_id: @chat.id)
    assert_select ".monitoring-active-filter", text: /Pourquoi le pari \?/
    assert_select ".monitoring-timeline__quote", count: 1
    assert_select ".monitoring-timeline__quote", text: "Pourquoi Fogg accepte-t-il le pari ?"

    get monitoring_path(@lea, tab: "timeline", module: "explorer")
    assert_select ".monitoring-timeline__item", count: 1
    assert_select ".monitoring-timeline__body", text: /a ouvert la fiche « Phileas Fogg » dans l'Explorer/
  end

  test "fiche d'un compte sans activité, filtre inconnu ignoré" do
    sign_in @admin
    get monitoring_path(@paul, tab: "timeline", module: "n'importe quoi", day: "pas une date")
    assert_response :success
    assert_select ".page-lead", text: /dernière action : Aucune/
    assert_select ".monitoring-timeline__body", text: /a créé son compte/
    assert_select ".monitoring-active-filter", count: 0
  end
end
