require "test_helper"

# Roman 2.0 : suivi du parcours personnel du lecteur dans l'Explorer.
# Les gestes passent par l'API (voir api_v1_exploration_test).
# Les données du parcours alimentent la carte et la frise sans sous-menu dédié.
class Roman::ExplorationsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @user = User.create!(
      email: "carte-#{SecureRandom.hex(3)}@example.com",
      password: "password123",
      admin: true
    )
    sign_in @user
  end

  def ask(question, mode:)
    chat = @user.chats.create!(
      book: @book,
      title: "Test",
      mode: mode
    )
    answerer = Roman::Rag::Answerer.new(chat)
    Roman::Rag::QuestionJournal.record(
      question,
      answerer.call(question),
      answerer
    )
    chat
  end

  def map
    get book_exploration_path(@book)
    assert_response :success

    JSON.parse(
      css_select(
        "turbo-frame#exploration [data-exploration-target=map]"
      ).sole["data-map"]
    )
  end

  test "fin d'une réponse dans le chat : le parcours et la fiche se rechargent" do
    get book_graph_path(@book)

    assert_select "[data-controller~=exploration][data-action*='explorer-chat:answered@window->exploration#refresh']"

    assert_select ".explorer[data-action*='explorer-chat:answered@window->graph#refreshSheetSoon']"
  end

  test "le chat est dépliable à la reprise d'une conversation ou au démarrage d'une nouvelle" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")

    get book_graph_path(@book, chat: chat.id)

    assert_select ".explorer[data-action*='explorer-chat:open@window->explorer-layout#expandChat']"
    assert_select ".explorer__chat form[data-explorer-new-chat]"
  end

  test "aucune exploration : la carte personnelle est vide" do
    data = map

    assert_empty data["visited"]
    assert_empty data["traversed"]
    assert_empty data["trail"]
  end

  test "le suivi de l'exploration est invisible et absent de la navbar" do
    get book_graph_path(@book)

    assert_response :success

    assert_select "[data-controller~=exploration][hidden]", 1
    assert_select ".app-navbar [data-controller~=exploration]", 0
    assert_select "#nav_exploration", 0
    assert_select ".graph__open-sidebar", 0

    assert_select "[data-controller~=exploration] turbo-frame#exploration[src=?]",
                  book_exploration_path(@book)
  end

  test "la page du graphe enregistre un geste qui apparaît sur la carte" do
    get book_graph_path(@book)

    root = css_select("[data-controller~=exploration]").sole
    graph = css_select("[data-controller~=graph]").sole

    post root["data-exploration-url-value"],
         params: {
           events: [
             {
               kind: "entity_opened",
               entity_id: @fogg.id
             }
           ]
         },
         as: :json

    assert_response :created
    assert_equal [@fogg.id], map["visited"].pluck("id")

    get graph["data-graph-fact-url-value"].sub(
      "RELATION_ID",
      @graph.relations.first.id.to_s
    )

    assert_response :success
  end

  test "Mon parcours : interrupteur sur la carte relié au suivi invisible" do
    get book_graph_path(@book)

    assert_select ".explorer__map .graph__overlay input[role=switch][data-graph-target=trailSwitch][data-action='graph#toggleTrail']"

    assert_select "[data-controller~=exploration][data-action*='graph:trail@window->exploration#toggle']"
  end

  test "effacer le parcours conserve les conversations et les activités des autres lecteurs" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")

    ExplorationEvent.create!(
      user: @user,
      book: @book,
      graph_version: @graph,
      kind: "entity_opened",
      entity_id: @fogg.id
    )

    other = User.create!(
      email: "autre-#{SecureRandom.hex(3)}@example.com",
      password: "password123"
    )

    ExplorationEvent.create!(
      user: other,
      book: @book,
      graph_version: @graph,
      kind: "entity_opened",
      entity_id: @fogg.id
    )

    delete book_exploration_path(@book)

    assert_redirected_to book_exploration_path(@book)

    assert_equal 0,
                 ExplorationEvent.where(user: @user, book: @book).count

    assert_equal 1,
                 ExplorationEvent.where(user: other).count,
                 "Le parcours des autres lecteurs est intact"

    assert Chat.exists?(chat.id)
    assert_empty map["visited"]
  end

  test "les questions restent enregistrées dans le journal d'exploration" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")

    assert ExplorationEvent.exists?(
      user: @user,
      book: @book,
      kind: "question_asked"
    )

    assert Chat.exists?(chat.id)
    assert_not_empty map["visited"]
  end

  test "une conversation existante peut être rouverte dans le chat de l'Explorer" do
    chat = ask("Qui est Passepartout ?", mode: "discussion")

    get book_chat_path(@book, chat),
        headers: { "Turbo-Frame" => "explorer_chat" }

    assert_response :success
    assert_select "turbo-frame#explorer_chat"
  end

  test "la carte reste strictement personnelle" do
    ask("Qui est Passepartout ?", mode: "discussion")

    sign_in User.create!(
      email: "voisin-#{SecureRandom.hex(3)}@example.com",
      password: "password123",
      admin: true
    )

    assert_empty map["visited"]
  end

  test "les données du parcours ne contiennent plus d'interface visible" do
    map

    assert_select "turbo-frame#exploration", 1
    assert_select "[data-exploration-target=map]", 1
    assert_select ".exploration", 0
    assert_select ".exploration__stats", 0
    assert_select ".exploration__questions", 0
    assert_select "button.exploration__reset", 0
    assert_select "progress", 0
  end
end
