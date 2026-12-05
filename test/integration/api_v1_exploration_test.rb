require "test_helper"

# Journal d'exploration : gestes enregistrés par l'API, et carte du lecteur qui en résulte (Roman::ExplorationMap).
class Roman::ApiV1ExplorationTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    @user = User.create!(email: "explo-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @passepartout = @graph.entities.find_by!(name: "Passepartout")
    sign_in @user
  end

  def ask(question)
    answerer = Roman::Rag::Answerer.new(@user.chats.create!(book: @book, title: "Test", mode: "discussion"))
    Roman::Rag::QuestionJournal.record(question, answerer.call(question), answerer)
  end

  def explore(*events)
    post "/api/v1/works/#{@book.id}/exploration", params: { events: events }, as: :json
    assert_response :created
    response.parsed_body
  end

  def map(user: @user, book: @book)
    Roman::ExplorationMap.new(user, book, book.active_graph_version).call.as_json
  end

  test "carte du lecteur : visites, lien suivi, frontière, fil d'Ariane, chapitres et questions" do
    relation = @graph.relations.where(subject_entity_id: [@fogg.id, @passepartout.id],
                                      object_entity_id: [@fogg.id, @passepartout.id]).first
    assert relation, "le faux graphe relie Passepartout et Fogg"
    result = explore({ kind: "entity_opened", entity_id: @fogg.id }, { kind: "entity_opened", entity_id: @passepartout.id },
                     { kind: "chapters_viewed", chapter_from: 1, chapter_to: 1 },
                     { kind: "question_asked", entity_id: @fogg.id }, # réservé au serveur : ignoré
                     { kind: "entity_opened", entity_id: 0 })         # entité inconnue : ignorée
    assert_equal 3, result["recorded"]
    ask("Qui est Passepartout ?")

    data = map
    visited = data["visited"].index_by { |v| v["id"] }
    assert visited[@fogg.id]["opened"]
    assert visited[@passepartout.id]["questions"].positive?, "entités mobilisées par la question"
    assert_includes data["traversed"].pluck("id"), relation.id, "deux fiches reliées ouvertes à la suite"
    assert_equal [@fogg.id, @passepartout.id], data["trail"].pluck("id")
    assert_equal [1, 2], data["trail"].pluck("step")
    assert_not_includes data["frontier"].pluck("id"), @fogg.id
    assert_equal "Phileas Fogg", visited[@fogg.id]["name"]
    assert_equal @fogg.id, data["traversed"].find { |t| t["id"] == relation.id }.values_at("source", "target").find { |id| id == @fogg.id }
    chapter = data["chapters"].find { |c| c["position"] == 1 }
    assert_equal 1, chapter["viewed"]
    assert chapter["coverage"].positive?
    assert_equal "Qui est Passepartout ?", data["questions"].first["question"]
    assert data["questions"].first["available"]
    assert_equal 1, data["stats"]["questions"]
    assert_equal 2, data["stats"]["characters_visited"]
  end

  test "exploration strictement personnelle : un autre lecteur ne voit rien" do
    explore({ kind: "entity_opened", entity_id: @fogg.id })
    data = map(user: User.create!(email: "voisin-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true))
    assert_empty data["visited"]
    assert_equal 0, data["events"]
  end

  test "graphe régénéré : la carte est reportée par la clé stable des entités" do
    book = roman_book!
    old_graph = building_graph!(sealed_corpus!(book, sha: Digest::SHA256.file(tiny_pdf_path).hexdigest))
    populate_graph!(old_graph)
    old_graph.start_consolidation!
    old_graph.finalize!
    old_graph.activate!
    old_fogg = old_graph.entities.find_by!(name: "Phileas Fogg")
    post "/api/v1/works/#{book.id}/exploration", params: { events: [{ kind: "entity_opened", entity_id: old_fogg.id }] },
                                                 as: :json
    Roman::Pipeline.process!(book: book, pdf_path: tiny_pdf_path, activate: :always, reprocess: true)
    new_graph = book.reload.active_graph_version
    assert_not_equal old_graph.id, new_graph.id
    data = map(book: book)
    assert_equal new_graph.id, data["graph_id"]
    assert_equal [new_graph.entities.find_by!(name: "Phileas Fogg").id], data["visited"].pluck("id")
  end

  test "sans session : 401 en JSON, rien n'est enregistré" do
    sign_out @user
    assert_no_difference -> { ExplorationEvent.count } do
      post "/api/v1/works/#{@book.id}/exploration", params: { events: [{ kind: "entity_opened", entity_id: @fogg.id }] }, as: :json
    end
    assert_response :unauthorized
  end

  test "une écriture sans corps JSON est refusée (protection CSRF de remplacement)" do
    assert_no_difference -> { ExplorationEvent.count } do
      post "/api/v1/works/#{@book.id}/exploration", params: { events: [{ kind: "entity_opened", entity_id: @fogg.id }] }
    end
    assert_response :unsupported_media_type
  end
end
