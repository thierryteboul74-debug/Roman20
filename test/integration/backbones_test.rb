require "test_helper"

# Inspection interne du registre des événements (Narrative Backbone, WI-1b) : administrateurs seulement.
class Roman::BackbonesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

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
    Roman::Narrative::Builder.call(@book.reload.active_graph_version, layers: %w[profiles])
    get book_backbone_path(@book)
    assert_response :success
    assert_select ".rds-callout code", /LAYERS=profiles,events,branches/
  end

  test "« Construire le Backbone » : couches manquantes en arrière-plan, sans retraiter le livre ; embranchements listés" do
    graph = @book.reload.active_graph_version
    assert_enqueued_with(job: Roman::BuildBackboneJob, args: [graph.id, "auto"]) do
      assert_no_difference -> { CorpusVersion.count } do
        post book_backbone_path(@book)
      end
    end
    assert_redirected_to book_backbone_path(@book)

    perform_enqueued_jobs(only: Roman::BuildBackboneJob)
    backbone = @book.reload.active_narrative_backbone
    assert_equal %w[profiles events branches], backbone.stats["layers"]
    assert backbone.narrative_branch_points.any?
    get book_backbone_path(@book)
    assert_select ".backbone-branches li", backbone.narrative_branch_points.count
    assert_select "form[action=?] button, form[action=?] input[type=submit]", book_backbone_path(@book), book_backbone_path(@book)

    NarrativeBackbone.start_build!(graph_version: graph, prompt_sha256: "a" * 64, items_expected: 3)
    assert_no_enqueued_jobs(only: Roman::BuildBackboneJob) { post book_backbone_path(@book) }
    get book_backbone_path(@book)
    assert_select "turbo-frame#backbone_progress[data-controller=frame-refresh]"
    assert_select ".backbone-building", /Construction du Backbone en cours/
    assert_select ".rds-phase", 4 # fiches, événements, vérification, embranchements
    assert_select "form[action=?]", book_backbone_path(@book), 0, "pas de second lancement pendant la construction"
    get book_backbone_path(@book, progress: 1)
    assert_select "turbo-frame#backbone_progress .progress-bar"

    # Plus aucune activité (serveur redémarré) : la construction se reprend
    travel 10.minutes do
      get book_backbone_path(@book, progress: 1)
      assert_select ".backbone-building", /arrêtée avant la fin/
      assert_enqueued_with(job: Roman::BuildBackboneJob) { post book_backbone_path(@book) }
    end
  end

  test "lecteur : page réservée aux administrateurs, aucun lien vers elle" do
    build_events!
    sign_in User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get book_backbone_path(@book)
    assert_redirected_to root_path
    assert_no_enqueued_jobs(only: Roman::BuildBackboneJob) { post book_backbone_path(@book) }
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
