require "test_helper"

# Inspection interne du registre des événements (Narrative Backbone, WI-1b) : administrateurs seulement.
class Roman::BackbonesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @admin = User.create!(email: "registre-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    sign_in @admin
  end

  def build_events! = Roman::Narrative::Builder.call(@book.reload.active_graph_version, layers: %w[profiles events])

  test "ordre du récit : événements par chapitre, statuts, citations ouvertes dans le tiroir, sans appel IA" do
    backbone = build_events!
    events = backbone.narrative_events.narrative_ordered.to_a
    assert events.any?
    assert_no_difference -> { LlmCall.count } do
      get book_backbone_path(@book)
    end
    assert_response :success
    assert_equal(events.map(&:stable_key), css_select("div[id].border").map { |node| node["id"] })
    evidence = NarrativeEvidence.where(narrative_backbone: backbone).first
    assert_select "a.citation--S[data-turbo-frame=source_drawer][href=?]",
                  book_passage_path(@book, evidence.chunk, event_evidence: evidence.id)
    assert_select ".rds-status", text: "vérifié"
    assert_select "dialog turbo-frame#source_drawer"
  end

  test "chronologie de l'histoire et filtres" do
    backbone = build_events!
    get book_backbone_path(@book, order: "story")
    assert_response :success
    assert_equal(backbone.narrative_events.story_ordered.map(&:stable_key),
                 css_select("div[id].border").map { |node| node["id"] })

    proposed = backbone.narrative_events.where(validation_status: "proposed").map(&:stable_key)
    get book_backbone_path(@book, filter: "proposed")
    assert_equal proposed.sort, css_select("div[id].border").map { |node| node["id"] }.sort
  end

  test "la citation d'un événement est surlignée dans son passage" do
    evidence = NarrativeEvidence.where(narrative_backbone: build_events!).first
    get book_passage_path(@book, evidence.chunk, event_evidence: evidence.id),
        headers: { "Turbo-Frame" => "source_drawer" }
    assert_response :success
    assert_equal evidence.quote, css_select("turbo-frame#source_drawer .source-text mark").sole.text
  end

  test "backbone sans événements : la page explique comment construire le registre" do
    Roman::Narrative::Builder.call(@book.reload.active_graph_version)
    get book_backbone_path(@book)
    assert_response :success
    assert_select ".rds-callout code", /LAYERS=profiles,events/
  end

  test "lecteur : page réservée aux administrateurs, aucun lien vers elle" do
    build_events!
    sign_in User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get book_backbone_path(@book)
    assert_redirected_to root_path
    get book_path(@book)
    assert_select "a[href=?]", book_backbone_path(@book), count: 0
  end

  test "administrateur : liens depuis la page du livre et l'étape du graphe" do
    get book_path(@book)
    assert_select "a[href=?]", book_backbone_path(@book)
    @admin.books << @book # écrans du pipeline : livres de la bibliothèque de l’administrateur
    get book_corpus_version_path(@book, @book.active_graph_version.corpus_version, step: "graphe")
    assert_select "a[href=?]", book_backbone_path(@book)
  end
end
