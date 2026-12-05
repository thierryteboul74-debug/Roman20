require "test_helper"

# Page du graphe et fiche d'une entité (le dessin, lui, est fait par graph_controller.js).
class Roman::GraphsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @user = User.create!(email: "graphe-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    sign_in @user
  end

  test "la page donne au contrôleur Stimulus des adresses valides" do
    get book_graph_path(@book)
    assert_response :success
    graph = css_select("[data-controller~=graph]").sole
    assert_select "turbo-frame#entity_sheet[data-graph-target=sheet]"
    get graph["data-graph-data-url-value"], params: { types: "character,location", nodes: 20 }
    assert response.parsed_body["nodes"].any?
    get graph["data-graph-entity-url-value"].sub("ENTITY_ID", @fogg.id.to_s)
    assert_response :success
  end

  test "fiche : liens, citation surlignée et voisins à ajouter au graphe" do
    get book_entity_path(@book, @fogg), params: { limit: 2 }
    sheet = css_select("turbo-frame#entity_sheet [data-graph-target=entity]").sole
    assert_equal @fogg.id.to_s, sheet["data-entity-id"]
    neighbours = JSON.parse(sheet["data-neighbours"])
    ids = neighbours["nodes"].pluck("id")
    assert_includes ids, @fogg.id
    assert_equal ids.uniq, ids
    assert_equal 2, neighbours["edges"].size
    assert neighbours["edges"].all? { |edge| ids.include?(edge["source"]) && ids.include?(edge["target"]) }

    get css_select(".entity-sheet__links a[data-turbo-frame=source_drawer]").first["href"]
    assert_select ".source-text mark"
  end

  test "fiche : questions adaptées au type, les questions déjà résolues d'abord" do
    chat = @user.chats.create!(book: @book, title: "Test", mode: "discussion")
    answerer = Roman::Rag::Answerer.new(chat)
    Roman::Rag::QuestionJournal.record("Que veut Phileas Fogg ?", answerer.call("Que veut Phileas Fogg ?"), answerer)
    get book_entity_path(@book, @fogg)
    assert_select "form[action=?] input[name=question][value=?]", book_chats_path(@book),
                  "Qui est Phileas Fogg et quel est son rôle dans le roman ?"
    questions = css_select(".entity-sheet .graph-question").map { |item| item.text.squish }
    assert_select "a.graph-question[href=?]", book_chat_path(@book, chat)
    assert_equal "Que veut Phileas Fogg ? · rouvrir", questions.first
    assert_includes questions, "Qui est Phileas Fogg et quel est son rôle dans le roman ?"

    get book_entity_path(@book, @graph.entities.find_by!(name: "Suez"))
    assert_select ".graph-question", /Que se passe-t-il au lieu « Suez »/
    assert_select ".graph-question", text: /Qui est/, count: 0
  end

  test "question de la fiche : conversation du chat du livre, question pré-remplie mais pas envoyée" do
    question = "Qui est Phileas Fogg et quel est son rôle dans le roman ?"
    assert_no_difference -> { Message.count } do
      post book_chats_path(@book), params: { question: question }
    end
    chat = @user.chats.where(book: @book, mode: "discussion").sole
    assert_redirected_to book_chat_path(@book, chat, question: question)
    follow_redirect!
    assert_select "textarea[name='message[content]']", text: question
  end

  test "frise : une barre par chapitre, avec le résumé du chapitre" do
    get book_graph_path(@book)
    chapters = @book.active_graph_version.corpus_version.chapters.order(:position)
    bars = css_select(".book-strip__bar")
    assert_equal chapters.pluck(:position).map(&:to_s), bars.pluck("data-position")
    get bars.first["data-summary-url"]
    assert_select "turbo-frame#source_drawer .source-title", /Résumé/
  end

  test "fiche limitée aux chapitres choisis" do
    get book_entity_path(@book, @fogg), params: { chapter_from: 1, chapter_to: 1 }
    assert_select ".entity-sheet__head", /dans les chapitres choisis/
    assert_equal ["1"], css_select(".presence .is-chosen").pluck("data-position")
  end

  test "l'entité d'un autre livre est introuvable" do
    other, = finalized_graph!
    other.activate!
    get book_entity_path(other.book, @fogg)
    assert_response :not_found
  end

  test "réservé aux administrateurs : page, fiche et données du graphe refusées, aucun lien sur la fiche du livre" do
    sign_in User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get book_graph_path(@book)
    assert_redirected_to root_path
    get book_entity_path(@book, @fogg)
    assert_redirected_to root_path
    get book_exploration_path(@book)
    assert_redirected_to root_path
    get "/api/v1/works/#{@book.id}/graph"
    assert_response :forbidden
    post "/api/v1/works/#{@book.id}/exploration", params: { events: [{ kind: "entity_opened", entity_id: @fogg.id }] },
                                                  as: :json
    assert_response :forbidden
    get book_path(@book)
    assert_select "a[href=?]", book_graph_path(@book), count: 0
  end

  test "livre sans graphe actif : retour à la page du livre" do
    book = roman_book!
    get book_graph_path(book)
    assert_redirected_to book_path(book)
  end
end
