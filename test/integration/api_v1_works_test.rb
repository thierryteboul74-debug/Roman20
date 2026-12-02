require "test_helper"

# API JSON de la page sandpit (frontend/) : livres, chapitres et résumés, passages, questions.
class Roman::ApiV1WorksTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    @user = User.create!(email: "api-#{SecureRandom.hex(3)}@example.com", password: "password123")
    UsersBook.create!(user: @user, book: @book)
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    sign_in @user
  end

  test "sans session : 401 en JSON (aucune redirection), aucune question traitée" do
    sign_out @user
    get "/api/v1/works"
    assert_response :unauthorized
    assert_no_difference -> { Message.count } do
      post "/api/v1/works/#{@book.id}/ask", params: { question: "Qui est Fogg ?" }, as: :json
    end
    assert_response :unauthorized
  end

  test "une écriture sans corps JSON est refusée (protection CSRF de remplacement)" do
    assert_no_difference -> { Message.count } do
      post "/api/v1/works/#{@book.id}/ask", params: { question: "Qui est Fogg ?" }
    end
    assert_response :unsupported_media_type
  end

  test "la conversation appartient à l'utilisateur connecté ; celle d'un autre est introuvable" do
    post "/api/v1/works/#{@book.id}/ask", params: { question: "Qui est Passepartout ?" }, as: :json
    chat = Chat.find(response.parsed_body["chat_id"])
    assert_equal @user, chat.user
    assert_match(/\ASandpit — /, chat.title)
    other = User.create!(email: "autre-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in other
    post "/api/v1/works/#{@book.id}/ask", params: { question: "Et Fix ?", chat_id: chat.id }, as: :json
    assert_response :not_found
  end

  test "liste des livres interrogeables avec statistiques" do
    get "/api/v1/works"
    work = response.parsed_body.find { |w| w["id"] == @book.id }
    assert work
    assert_equal %w[macro meso micro], work["corpus"]["chunks"].keys.sort
    assert_equal %w[book chapter macro], work["summaries"].keys.sort
  end

  test "question : réponse, profil, et sources dont les libellés correspondent aux citations" do
    post "/api/v1/works/#{@book.id}/ask", params: { question: "Raconte le voyage de Phileas Fogg dans l'ordre." }, as: :json
    assert_response :success
    body = response.parsed_body
    assert_equal "global", body["analysis"]["profile"]
    assert body["answer"].include?("[S1]")
    assert_equal "S1", body["passages"].first["label"]
    labels = body["summaries"].map { |s| s["label"] }
    assert_includes labels, "R"
    assert labels.any? { |l| l.start_with?("C") } && labels.any? { |l| l.start_with?("M") }
    assert body["itinerary"].any?
    chat_id = body["chat_id"]

    post "/api/v1/works/#{@book.id}/ask", params: { question: "Et Passepartout ?", chat_id: chat_id }, as: :json
    assert_equal chat_id, response.parsed_body["chat_id"], "suite de la même conversation"
  end

  test "chapitres avec résumés, passage intégral" do
    get "/api/v1/works/#{@book.id}/chapters"
    chapters = response.parsed_body["chapters"]
    assert chapters.all? { |c| c["summary"] && c["episodes"].any? }
    assert response.parsed_body["synopsis"]

    chunk = @book.corpus_versions.sole.chunks.meso.first
    get "/api/v1/works/#{@book.id}/chunks/#{chunk.id}"
    assert_equal chunk.content, response.parsed_body["text"]
    assert_equal "macro", response.parsed_body["parent_level"]
  end

  test "suggestions : les 15 questions de la campagne pour SON livre, aucune pour un autre livre" do
    @book.update!(title: "Le Tour du monde en quatre-vingts jours")
    get "/api/v1/works/#{@book.id}/suggestions"
    assert_equal 15, response.parsed_body["questions"].size

    @book.update!(title: "Alice au pays des merveilles")
    get "/api/v1/works/#{@book.id}/suggestions"
    assert_empty response.parsed_body["questions"]
  end
end
