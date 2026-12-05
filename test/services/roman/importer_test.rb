require "test_helper"

# Import PDF -> version de corpus : réutilise le pipeline du labo, idempotent et atomique.
class Roman::ImporterTest < ActiveSupport::TestCase
  test "un PDF devient une version de corpus découpée, prête pour les embeddings" do
    book = roman_book!
    corpus = Roman::Ingestion::Importer.call(book: book, pdf_path: tiny_pdf_path)
    assert_equal "embedding", corpus.status
    assert_empty ActiveStorage::Attachment.where(record: corpus), "PDF non conservé"
    assert_equal %w[I II], corpus.chapters.order(:position).pluck(:title)
    counts = corpus.chunks.group(:level).count
    assert_equal %w[macro meso micro], counts.keys.sort
    assert counts["micro"] >= counts["meso"]
    corpus.chunks.each { |c| assert_equal c.content, corpus.content[c.start_char...c.end_char], "positions du chunk #{c.id}" }
    assert corpus.chunks.micro.all? { |c| c.parent&.level == "meso" && c.chapter && c.page_start }
    assert_equal 3, corpus.chunks.maximum(:page_end)
  end

  test "réimport du même PDF : la version existante est réutilisée (aucun doublon)" do
    book = roman_book!
    first = Roman::Ingestion::Importer.call(book: book, pdf_path: tiny_pdf_path)
    assert_no_difference(-> { CorpusVersion.count } => 0, -> { Chunk.count } => 0) do
      assert_equal first, Roman::Ingestion::Importer.call(book: book, pdf_path: tiny_pdf_path)
    end
  end

  test "embeddings : seuls les micro-chunks sans vecteur sont calculés, par lots" do
    corpus = Roman::Ingestion::Importer.call(book: roman_book!, pdf_path: tiny_pdf_path)
    total = Roman::Ingestion::Embedder.call(corpus)
    assert_equal corpus.chunks.micro.count, total
    assert_equal 0, corpus.chunks.micro.where(embedding: nil).count
    assert_equal 0, Roman::Ingestion::Embedder.call(corpus) # reprise : rien à refaire
    corpus.seal!
    assert_equal "sealed", corpus.reload.status
  end
end
