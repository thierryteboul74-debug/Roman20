require "test_helper"

# Suivi de la construction du Backbone : étapes déduites des appels IA du run, sans rien écrire.
class Roman::NarrativeBuildProgressTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.reload.active_graph_version
  end

  test "construction terminée : toutes les étapes faites, 100 %, aucun temps restant" do
    backbone = Roman::Narrative::Builder.call(@graph, layers: %w[branches])
    progress = Roman::Narrative::BuildProgress.new(backbone)
    assert progress.finished?
    assert_equal 100, progress.percent
    assert_equal 0, progress.remaining_seconds
    assert_equal %w[profiles events evidence branches], progress.phases.map(&:key)
    assert(progress.phases.all? { |p| p.state == :done })
    assert progress.calls_count.positive?
  end

  test "construction en cours : la première étape non terminée est en cours, les suivantes à venir" do
    backbone = NarrativeBackbone.start_build!(graph_version: @graph, prompt_sha256: "b" * 64, items_expected: 5)
    progress = Roman::Narrative::BuildProgress.new(backbone)
    assert_equal :running, progress.status
    assert_equal %i[current pending pending pending], progress.phases.map(&:state)
    assert progress.phases[1].total.positive?, "appels attendus pour les événements calculés comme la passe"
    assert progress.remaining_seconds.positive?
    assert_operator progress.percent, :<, 100

    travel(10.minutes) { assert Roman::Narrative::BuildProgress.new(backbone).stalled? }
  end
end
