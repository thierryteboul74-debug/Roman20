require "test_helper"

# Données du graphe : API JSON lue par graph_controller.js, et fiche et frise de Roman::GraphExplorer.
class Roman::ApiV1GraphTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @user = User.create!(email: "graphe-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    sign_in @user
  end

  def explorer(**params) = Roman::GraphExplorer.new(@graph, user: @user, params: params)

  test "sans session : 401 en JSON, aucune redirection" do
    sign_out @user
    get "/api/v1/works/#{@book.id}/graph"
    assert_response :unauthorized
  end

  test "vue initiale : filtre par type, nombre de nœuds et de liens limités" do
    get "/api/v1/works/#{@book.id}/graph", params: { types: "character", nodes: 2, edges: 1 }
    body = response.parsed_body
    assert body["nodes"].all? { |n| n["type"] == "character" }
    assert_operator body["nodes"].size, :<=, 2
    assert_operator body["edges"].size, :<=, 1
    ids = body["nodes"].map { |n| n["id"] }
    assert body["edges"].all? { |e| ids.include?(e["source"]) && ids.include?(e["target"]) }
    assert body["types"]["location"].positive?
  end

  test "voisinage d'une entité : détails, alias, chapitres, liens avec citations" do
    fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    body = explorer(limit: 2, types: "location").entity(fogg.id).as_json
    assert_equal "Phileas Fogg", body["entity"]["name"]
    assert body["entity"]["aliases"].any?
    chapters = body["entity"]["chapters"]
    assert_equal @book.corpus_versions.sole.chapters.order(:position).pluck(:title), chapters.map { |c| c["title"] },
                 "tous les chapitres, dans l'ordre, y compris ceux sans mention"
    assert chapters.sum { |c| c["mentions"] }.positive?
    assert_operator body["edges"].size, :<=, 2
    assert body["edges"].all? { |e| e["quotes"].any? }
    assert body["nodes"].reject { |n| n["id"] == fogg.id }.all? { |n| n["type"] == "location" }
  end

  test "frise du livre : une entrée par chapitre, dans l'ordre" do
    chapters = explorer.timeline.as_json["chapters"]
    assert_equal @book.corpus_versions.sole.chapters.order(:position).pluck(:position), chapters.map { |c| c["position"] }
    assert chapters.any? { |c| c["entities"].positive? && c["relations"].positive? }
    assert_equal [false], chapters.map { |c| c["preamble"] }.uniq, "le mini-PDF n'a pas de préambule"
  end

  test "filtre par chapitre : seules les entités mentionnées et les relations prouvées dans ce chapitre" do
    corpus = @book.corpus_versions.sole
    chapter = corpus.chapters.order(:position).last
    get "/api/v1/works/#{@book.id}/graph", params: { chapter_from: chapter.position, chapter_to: chapter.position, nodes: 50 }
    body = response.parsed_body
    assert_equal chapter.position, body["scope"]["from"]
    in_chapter = EntityMention.joins(:chunk).where(graph_version_id: @graph.id, chunks: { chapter_id: chapter.id })
                              .distinct.pluck(:entity_id)
    assert body["nodes"].any?
    assert body["nodes"].all? { |n| in_chapter.include?(n["id"]) }
    proven = RelationEvidence.joins(:chunk).where(graph_version_id: @graph.id, chunks: { chapter_id: chapter.id })
                             .distinct.pluck(:relation_id)
    assert body["edges"].all? { |e| proven.include?(e["id"]) }

    get "/api/v1/works/#{@book.id}/graph", params: { chapter_to: -1 }
    assert_empty response.parsed_body["nodes"], "marque-page avant le premier chapitre : rien n'est encore apparu"
  end
end
