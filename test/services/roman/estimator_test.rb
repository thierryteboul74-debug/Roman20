require "test_helper"

# Analyse gratuite d'un PDF avant traitement : aucun appel IA, coûts estimés depuis config/roman_ai.yml.
class RomanEstimatorTest < ActiveSupport::TestCase
  test "compte pages, sections et chunks, et estime chaque étape sans appeler l'IA" do
    result = Roman::Estimator.call(tiny_pdf_path)

    assert_equal 3, result.pages
    assert_equal Digest::SHA256.file(tiny_pdf_path).hexdigest, result.sha256
    assert(result.chapters.any? { |c| c[:title].include?("II") })
    assert result.chunks["micro"].positive?
    assert_operator result.chunk_stats["micro"][:max], :<=, result.chunk_stats["macro"][:max]

    extraction = result.steps.find { |s| s.label.start_with?("Extraction") }
    assert_equal result.chunks["micro"], extraction.calls
    assert_operator result.max_usd, :>=, result.total_usd
    assert result.total_usd.positive?
    assert_operator result.total_duration_s, :>=, Roman::DurationModel::INGESTION_SECONDS
    assert(result.steps.all? { |step| !step.duration_s.nil? })
    assert_empty @fake_ai.calls if @fake_ai.respond_to?(:calls)
    assert_equal 0, LlmCall.count
  end
end
