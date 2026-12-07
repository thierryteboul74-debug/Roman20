require "test_helper"

# « Mon exploration » : sous-menu « Explorer » de la barre latérale (les gestes passent par l'API, voir api_v1_exploration_test).
class Roman::ExplorationsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @user = User.create!(email: "carte-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    sign_in @user
  end

  def ask(question, mode:)
    chat = @user.chats.create!(book: @book, title: "Test", mode: mode)
    answerer = Roman::Rag::Answerer.new(chat)
    Roman::Rag::QuestionJournal.record(question, answerer.call(question), answerer)
    chat
  end

  def map
    get book_exploration_path(@book)
    assert_response :success
    JSON.parse(css_select("turbo-frame#exploration [data-exploration-target=map]").sole["data-map"])
  end

  test "fin d'une réponse dans le chat de l'Explorer : « Mes questions » et la fiche se rechargent" do
    get book_graph_path(@book)
    assert_select "#nav_exploration[data-action*='explorer-chat:answered@window->exploration#refresh']"
    assert_select ".explorer[data-action*='explorer-chat:answered@window->graph#refreshSheetSoon']"
  end

  test "le chat est dépliable à la reprise d'une conversation ou au démarrage d'une nouvelle" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")
    get book_graph_path(@book, chat: chat.id)

    assert_select ".explorer[data-action*='explorer-chat:open@window->explorer-layout#expandChat']"
    assert_select ".explorer__chat form[data-explorer-new-chat]"
  end

  test "rien d'exploré : explication, sans case ni statistiques" do
    assert_empty map["visited"]
    assert_select ".exploration__stats", 0
    assert_select "[data-exploration-target=toggle]", 0
  end

  test "la page du graphe enregistre un geste, qui apparaît sur la carte" do
    get book_graph_path(@book)
    root = css_select("[data-controller~=exploration]").sole
    graph = css_select("[data-controller~=graph]").sole
    assert_select ".app-navbar #nav_exploration turbo-frame#exploration[src=?]", book_exploration_path(@book)
    post root["data-exploration-url-value"], params: { events: [{ kind: "entity_opened", entity_id: @fogg.id }] }, as: :json
    assert_response :created
    assert_equal [@fogg.id], map["visited"].pluck("id")
    assert_select ".exploration__progress", /de l'univers exploré/
    assert_select "input[role=switch][data-exploration-target=toggle]", 0 # l'interrupteur est sur la carte
    assert_select "button.exploration__reset", /Effacer mon parcours/
    get graph["data-graph-fact-url-value"].sub("RELATION_ID", @graph.relations.first.id.to_s)
    assert_response :success
  end

  test "« Mon parcours » : interrupteur sur la carte, relayé à la barre latérale" do
    get book_graph_path(@book)
    assert_select ".explorer__map .graph__overlay input[role=switch][data-graph-target=trailSwitch][data-action='graph#toggleTrail']"
    assert_select "#nav_exploration[data-action*='graph:trail@window->exploration#toggle']"
  end

  test "effacer mon parcours : gestes et questions du lecteur sur ce livre, conversations conservées" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")
    ExplorationEvent.create!(user: @user, book: @book, graph_version: @graph, kind: "entity_opened", entity_id: @fogg.id)
    other = User.create!(email: "autre-#{SecureRandom.hex(3)}@example.com", password: "password123")
    ExplorationEvent.create!(user: other, book: @book, graph_version: @graph, kind: "entity_opened", entity_id: @fogg.id)

    get book_exploration_path(@book)
    form = css_select("form:has(button.exploration__reset)").sole
    assert_equal "Effacer votre parcours ?", form["data-turbo-confirm"]
    assert_equal "danger", form["data-confirm-tone"]

    delete book_exploration_path(@book)
    assert_redirected_to book_exploration_path(@book)
    assert_equal 0, ExplorationEvent.where(user: @user, book: @book).count
    assert_equal 1, ExplorationEvent.where(user: other).count, "le parcours des autres lecteurs est intact"
    assert Chat.exists?(chat.id)
    follow_redirect!
    assert_select ".exploration__count", "0"
    assert_select "button.exploration__reset", 0
  end

  test "mes questions : rouvrir leur conversation du chat du livre" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")
    map
    assert_select ".nav-history__list a[data-explorer-chat-link][data-turbo-frame=explorer_chat][href=?]",
                  book_chat_path(@book, chat), text: /Passepartout/

    get book_chat_path(@book, chat), headers: { "Turbo-Frame" => "explorer_chat" }
    assert_response :success
    assert_select "turbo-frame#explorer_chat"
  end

  test "carte strictement personnelle" do
    ask("Qui est Passepartout ?", mode: "discussion")
    sign_in User.create!(email: "voisin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    assert_empty map["visited"]
    assert_select "[data-explorer-chat-link], [data-explorer-ask]", 0
  end

  test "mes questions : repliées avec leur nombre, et on peut en retirer une (toutes ses occurrences)" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")
    ask("Qui est Passepartout ?", mode: "discussion")
    ask("Où va Phileas Fogg ?", mode: "discussion")
    map
    assert_select "details.exploration__questions:not([open]) .exploration__count", "2"
    event = ExplorationEvent.where(user: @user, kind: "question_asked").order(:id).first
    delete book_exploration_question_path(@book, event)
    assert_redirected_to book_exploration_path(@book)
    assert_equal ["Où va Phileas Fogg ?"],
                 ExplorationEvent.where(user: @user, kind: "question_asked").map { |e| e.payload["question"] }
    assert Chat.exists?(chat.id), "la conversation du Chat est conservée"
    map
    assert_select ".exploration__count", "1"

    delete book_exploration_question_path(@book, event) # déjà retirée : sans erreur
    assert_redirected_to book_exploration_path(@book)
  end

  test "on ne retire pas la question d'un autre lecteur" do
    ask("Qui est Passepartout ?", mode: "discussion")
    event = ExplorationEvent.where(user: @user, kind: "question_asked").sole
    sign_in User.create!(email: "voisin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    delete book_exploration_question_path(@book, event)
    assert ExplorationEvent.exists?(event.id)
  end

  test "rien d'exploré : pas de jauge, les questions annoncées" do
    map
    assert_select "progress", 0
    assert_select ".exploration", /Vos questions sur ce livre apparaîtront ici/
  end
end
