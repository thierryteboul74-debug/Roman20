require "test_helper"

# « Mon exploration » : panneau à côté du graphe (les gestes passent par l'API, voir api_v1_exploration_test).
class Roman::ExplorationsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @user = User.create!(email: "carte-#{SecureRandom.hex(3)}@example.com", password: "password123")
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

  test "rien d'exploré : explication, sans case ni statistiques" do
    assert_empty map["visited"]
    assert_select ".exploration__stats", 0
    assert_select "[data-exploration-target=toggle]", 0
  end

  test "la page du graphe enregistre un geste, qui apparaît sur la carte" do
    get book_graph_path(@book)
    root = css_select("[data-controller~=exploration]").sole
    assert_select "turbo-frame#exploration[src=?]", book_exploration_path(@book)
    post root["data-exploration-url-value"], params: { events: [{ kind: "entity_opened", entity_id: @fogg.id }] }, as: :json
    assert_response :created
    assert_equal [@fogg.id], map["visited"].pluck("id")
    assert_select ".exploration__stats dd", /\A1\/#{@graph.entities.where(entity_type: "character").count}/
    get root["data-graph-fact-url-value"].sub("RELATION_ID", @graph.relations.first.id.to_s)
    assert_response :success
  end

  test "mes questions : rouvrir la conversation du chat RAG, ou reposer celle d'un autre chat" do
    chat = ask("Qui est Passepartout ?", mode: "rag")
    ask("Qui est Fix ?", mode: "discussion")
    map
    assert_select "a.rag-examples__question[href=?]", book_rag_chat_path(@book, chat), text: /Passepartout/
    assert_select "form button.rag-examples__question", text: /Fix/
  end

  test "carte strictement personnelle" do
    ask("Qui est Passepartout ?", mode: "rag")
    sign_in User.create!(email: "voisin-#{SecureRandom.hex(3)}@example.com", password: "password123")
    assert_empty map["visited"]
    assert_select ".rag-examples__question", 0
  end
end
