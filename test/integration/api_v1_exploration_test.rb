require "test_helper"

# Étape 5.3 : API du cache des réponses (cached, avis) et de la carte du lecteur (journal d'exploration).
class Roman::ApiV1ExplorationTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    @user = User.create!(email: "explo-#{SecureRandom.hex(3)}@example.com", password: "password123")
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @passepartout = @graph.entities.find_by!(name: "Passepartout")
    sign_in @user
  end

  def ask(question, **extra)
    post "/api/v1/works/#{@book.id}/ask", params: { question: question, **extra }, as: :json
    assert_response :success
    response.parsed_body
  end

  def explore(*events)
    post "/api/v1/works/#{@book.id}/exploration", params: { events: events }, as: :json
    assert_response :created
    response.parsed_body
  end

  def map
    get "/api/v1/works/#{@book.id}/exploration"
    assert_response :success
    response.parsed_body
  end

  test "ask : la 2e fois, réponse conservée (cached), gratuite, avec le même contexte ; Régénérer recalcule" do
    first = ask("Qui est Passepartout ?")
    assert_equal false, first["cached"]
    assert first["answer_record_id"]

    sign_in User.create!(email: "autre-#{SecureRandom.hex(3)}@example.com", password: "password123")
    second = ask("qui est passepartout")
    assert_equal true, second["cached"]
    assert_equal "exact", second["cache"]["level"]
    assert_equal 0.0, second["cost_usd"]
    assert_equal first["answer"], second["answer"]
    assert_equal first["passages"].pluck("chunk_id"), second["passages"].pluck("chunk_id")
    assert_equal first["analysis"], second["analysis"]
    assert_not_includes second.to_json, @user.email, "jamais l'auteur d'origine"

    fresh = ask("qui est passepartout", fresh: true)
    assert_equal false, fresh["cached"]
  end

  test "avis 👎 : la réponse est retirée du partage ; l'avis d'un autre lecteur sur ce message est refusé" do
    body = ask("Qui est Passepartout ?")
    post "/api/v1/works/#{@book.id}/feedback", params: { message_id: body["message_id"], value: "down" }, as: :json
    assert_response :success
    assert_equal true, response.parsed_body["revoked"]
    assert AnswerRecord.find(body["answer_record_id"]).revoked?

    sign_in User.create!(email: "intrus-#{SecureRandom.hex(3)}@example.com", password: "password123")
    post "/api/v1/works/#{@book.id}/feedback", params: { message_id: body["message_id"], value: "up" }, as: :json
    assert_response :not_found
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
    sign_in User.create!(email: "voisin-#{SecureRandom.hex(3)}@example.com", password: "password123")
    data = map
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
    get "/api/v1/works/#{book.id}/exploration"
    data = response.parsed_body
    assert_equal new_graph.id, data["graph_id"]
    assert_equal [new_graph.entities.find_by!(name: "Phileas Fogg").id], data["visited"].pluck("id")
  end

  test "rouvrir une réponse conservée : même réponse et même contexte, sans appel IA ; celle d'un autre est introuvable" do
    body = ask("Qui est Passepartout ?")
    assert_no_difference -> { AiSpendEntry.count } do
      get "/api/v1/works/#{@book.id}/answers/#{body["message_id"]}"
    end
    assert_response :success
    reopened = response.parsed_body
    assert_equal [body["answer"], "Qui est Passepartout ?", true], reopened.values_at("answer", "question", "reopened")
    assert_equal body["passages"].pluck("chunk_id"), reopened["passages"].pluck("chunk_id")
    sign_in User.create!(email: "curieux-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get "/api/v1/works/#{@book.id}/answers/#{body["message_id"]}"
    assert_response :not_found
  end

  test "fiche d'une entité : ses questions déjà résolues" do
    ask("Qui est Passepartout ?")
    get "/api/v1/works/#{@book.id}/graph/entities/#{@passepartout.id}"
    assert_response :success
    questions = response.parsed_body["questions"]
    assert_equal ["Qui est Passepartout ?"], questions.pluck("question")
    assert questions.first["mine"]
  end
end
