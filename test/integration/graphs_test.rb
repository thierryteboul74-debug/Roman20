require "test_helper"

# Page du graphe et fiche d'une entité (le dessin, lui, est fait par graph_controller.js).
class Roman::GraphsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @user = User.create!(email: "graphe-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in @user
  end

  # Échange du chat RAG dont la réponse est le texte donné.
  def cited_turn(text)
    chat = @user.chats.create!(book: @book, title: "Test", mode: "rag")
    responder = lambda do |conversation, _instructions, question|
      conversation.messages.create!(role: "user", content: question)
      [conversation.messages.create!(role: "assistant", content: text), { input: 10, output: 10 }]
    end
    Roman::Rag::Answerer.new(chat, responder: responder).call("Que fait Passepartout pour Phileas Fogg ?", fresh: true)
    RagTurn.for(chat).sole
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
    chat = @user.chats.create!(book: @book, title: "Test", mode: "rag")
    answerer = Roman::Rag::Answerer.new(chat)
    Roman::Rag::QuestionJournal.record("Que veut Phileas Fogg ?", answerer.call("Que veut Phileas Fogg ?"), answerer)
    get book_entity_path(@book, @fogg)
    questions = css_select(".entity-sheet .rag-examples__question").map { |item| item.text.squish }
    assert_select "a.rag-examples__question[href=?]", book_rag_chat_path(@book, chat)
    assert_equal "Que veut Phileas Fogg ? · rouvrir", questions.first
    assert_includes questions, "Qui est Phileas Fogg et quel est son rôle dans le roman ?"

    get book_entity_path(@book, @graph.entities.find_by!(name: "Suez"))
    assert_select ".rag-examples__question", /Que se passe-t-il au lieu « Suez »/
    assert_select ".rag-examples__question", text: /Qui est/, count: 0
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

  test "« Voir dans le graphe » : entités de la question et faits cités seulement" do
    turn = cited_turn("Passepartout accompagne Fogg [F1].")
    get book_rag_chat_path(@book, turn.answer.chat)
    assert_select "a[href=?]", book_graph_path(@book, answer: turn.answer)

    get book_graph_path(@book, answer: turn.answer)
    focus = JSON.parse(css_select("[data-controller~=graph]").sole["data-graph-focus-value"])
    assert_equal [turn.facts.first["relation_id"]], focus["edges"].pluck("id")
    assert_equal turn.graph_focus[:entity_ids].sort, focus["nodes"].pluck("id").sort
    assert_select ".graph__focus a[href=?]", book_rag_chat_path(@book, turn.answer.chat)
    assert_empty cited_turn("Rien de cité.").graph_focus[:relation_ids]
  end

  test "la réponse d'un autre lecteur ne peut pas être mise en évidence" do
    turn = cited_turn("Passepartout accompagne Fogg [F1].")
    sign_in User.create!(email: "intrus-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get book_graph_path(@book, answer: turn.answer)
    assert_response :not_found
  end

  test "l'entité d'un autre livre est introuvable" do
    other, = finalized_graph!
    other.activate!
    get book_entity_path(other.book, @fogg)
    assert_response :not_found
  end

  test "livre sans graphe actif : retour à la page du livre" do
    book = roman_book!
    get book_graph_path(book)
    assert_redirected_to book_path(book)
  end
end
