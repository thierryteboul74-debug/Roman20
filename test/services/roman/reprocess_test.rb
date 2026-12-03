require "test_helper"

# Retraitement d'un livre avec le pipeline actuel (ex. nettoyage /4 qui retire les filigranes) :
# nouvelle version de corpus, nouveau graphe activé, l'ancienne version reste intacte.
class RomanReprocessTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    @sha = Digest::SHA256.file(tiny_pdf_path).hexdigest
  end

  # Ancienne version du même PDF, produite avant la migration 028 (cleaning_version NULL), graphe actif.
  def old_version!
    graph = building_graph!(sealed_corpus!(@book, sha: @sha))
    populate_graph!(graph)
    graph.start_consolidation!
    graph.finalize!
    graph.activate!
    graph.reload
  end

  test "un corpus du pipeline actuel n'est pas périmé ; un corpus antérieur à la migration 028 l'est" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    current = @book.corpus_versions.last
    assert_equal RomanPipeline::DocumentPipeline::CLEANING_VERSION, current.cleaning_version
    refute current.outdated_pipeline?
    assert sealed_corpus!(roman_book!).outdated_pipeline?
  end

  test "sans retraitement le même PDF réutilise l'ancienne version ; avec, une nouvelle version est créée une seule fois" do
    old = old_version!.corpus_version
    assert_equal old, Roman::Ingestion::Importer.call(book: @book, pdf_path: tiny_pdf_path)

    fresh = Roman::Ingestion::Importer.call(book: @book, pdf_path: tiny_pdf_path, reprocess: true)
    assert_equal 2, fresh.version
    refute fresh.outdated_pipeline?
    assert_equal fresh, Roman::Ingestion::Importer.call(book: @book, pdf_path: tiny_pdf_path, reprocess: true)
  end

  test "retraitement complet : nouveau graphe actif, ancien archivé, ancienne version intacte" do
    old_graph = old_version!
    old_corpus = old_graph.corpus_version
    old_chunks = old_corpus.chunks.pluck(:id, :content)

    result = Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, activate: :always, reprocess: true)

    assert_equal :ready, result.status
    assert_equal 2, result.corpus_version.version
    assert_equal "sealed", result.corpus_version.status
    assert_equal "active", result.graph_version.activation_state
    assert_equal "archived", old_graph.reload.activation_state
    assert_equal old_chunks, old_corpus.reload.chunks.pluck(:id, :content)
    assert_equal result.graph_version, @book.reload.active_graph_version
  end
end
