require "test_helper"

# Suivi en direct d'un traitement : phases dans l'ordre du pipeline, avancement et temps restant.
class RomanProgressReportTest < ActiveSupport::TestCase
  setup { @book = roman_book! }

  test "essai partiel : l'extraction du graphe est l'étape en cours, avec un temps restant" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, extraction_limit: 1)
    progress = Roman::ProgressReport.new(@book.corpus_versions.last)

    assert_equal %w[texte embeddings resumes graphe finalisation], progress.phases.map(&:key)
    assert_equal %i[done done done current pending], progress.phases.map(&:state)
    graph = progress.current_phase
    assert_equal 1, graph.done
    assert_operator graph.total, :>, 1
    assert_equal :running, progress.status # écritures récentes
    assert progress.remaining_seconds.positive?
    assert_operator progress.calls_count, :>, 0

    travel 10.minutes do
      assert_equal :paused, Roman::ProgressReport.new(@book.corpus_versions.last).status
    end
  end

  test "traitement complet : toutes les phases sont terminées, plus rien à attendre" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    progress = Roman::ProgressReport.new(@book.corpus_versions.last)
    assert(progress.phases.all? { |p| p.state == :done })
    travel(10.minutes) { assert Roman::ProgressReport.new(@book.corpus_versions.last).finished? }
  end

  test "durée murale : moyenne historique divisée par le nombre d'appels simultanés" do
    assert_in_delta 5.1 / RomanAi.config.kg_extraction.concurrency, Roman::DurationModel.wall_seconds_per_call("kg_extraction"), 0.01
    assert_equal (10 * 5.1 / RomanAi.config.kg_extraction.concurrency).round, Roman::DurationModel.seconds_for("kg_extraction", 10)
  end
end
