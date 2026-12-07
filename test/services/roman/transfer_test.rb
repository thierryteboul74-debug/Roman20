require "test_helper"

# Transfert d'un livre traité entre bases : export puis import, sans appel IA, triggers actifs.
class Roman::TransferTest < ActiveSupport::TestCase
  setup do
    @source = roman_book!
    Roman::Pipeline.process!(book: @source, pdf_path: tiny_pdf_path)
    @target = roman_book!
    @file = Rails.root.join("tmp/roman_transfer_#{SecureRandom.hex(4)}.roman.json.gz").to_s
  end

  teardown { FileUtils.rm_f(@file) }

  test "un livre exporté puis importé est identique, actif, et ne coûte aucun appel IA" do
    exported = Roman::Transfer::Exporter.call(book: @source, path: @file)
    calls_before = @fake_ai.calls.dup
    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    assert_equal calls_before, @fake_ai.calls, "aucun appel IA pendant l'import"

    source_graph = @source.reload.active_graph_version
    graph = @target.reload.active_graph_version
    assert_equal stats[:graph_version_id], graph.id
    assert_equal %w[finalized active], [graph.status, graph.activation_state]
    assert_equal "sealed", graph.corpus_version.status
    assert stats[:graph_reusable_by_pipeline]
    assert_equal exported[:chunks], graph.corpus_version.chunks.count

    { chunks: ->(g) { g.corpus_version.chunks.order(:level, :position).pluck(:level, :content, :page_start) },
      embeddings: ->(g) { g.corpus_version.chunks.micro.order(:position).pluck(:embedding) },
      summaries: ->(g) { g.corpus_version.corpus_summaries.order(:level, :position).pluck(:level, :content) },
      entities: ->(g) { g.entities.order(:normalized_name).pluck(:name, :entity_type) },
      aliases: ->(g) { g.entity_aliases.order(:normalized_alias).pluck(:normalized_alias, :mention_count) },
      relations: lambda { |g|
        g.relations.joins(:predicate, :subject_entity, :object_entity).order("entities.name", "predicates.code")
         .pluck("entities.name", "predicates.code", :confidence_score)
      },
      evidences: ->(g) { RelationEvidence.where(graph_version: g).order(:quote).pluck(:quote, :start_char) } }
      .each { |name, read| assert_equal read.call(source_graph), read.call(graph), "#{name} identiques" }

    # Les preuves et mentions pointent bien vers les chunks du NOUVEAU corpus (citations exactes).
    assert RelationEvidence.where(graph_version: graph).all? { |e| e.chunk.content[e.start_char...e.end_char] == e.quote }
    assert EntityMention.where(graph_version: graph).all? { |m| m.chunk.corpus_version_id == graph.corpus_version_id }
    assert_empty Roman::Integrity.problems
  end

  test "l'export embarque la fiche : la base d'arrivée peut créer le livre absent puis l'importer" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    sheet = JSON.parse(Zlib::GzipReader.open(@file, &:read)).fetch("book")
    assert_equal @source.title, sheet.dig("attributes", "title")
    assert_equal "Verne", sheet.dig("author", "last_name")

    sheet["attributes"]["title"] = "Absent de cette base #{SecureRandom.hex(4)}"
    book = Roman::Transfer::BookSheet.find_or_create!(sheet)
    Roman::Transfer::Importer.call(path: @file, book: book)
    assert_equal "finalized", book.reload.active_graph_version.status
  end

  test "après import, relancer le pipeline sur le même PDF ne refait (et ne repaie) rien" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    Roman::Transfer::Importer.call(path: @file, book: @target)
    calls_before = @fake_ai.calls.dup
    result = Roman::Pipeline.process!(book: @target, pdf_path: tiny_pdf_path)
    assert_equal :ready, result.status
    assert_equal @target.active_graph_version, result.graph_version
    assert_equal calls_before, @fake_ai.calls
  end

  test "un second import du même PDF est refusé, sans rien écrire" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    Roman::Transfer::Importer.call(path: @file, book: @target)
    counts = [CorpusVersion.count, GraphVersion.count, LlmCall.count]
    error = assert_raises(Roman::Transfer::Error) { Roman::Transfer::Importer.call(path: @file, book: @target) }
    assert_match(/déjà importé/, error.message)
    assert_equal counts, [CorpusVersion.count, GraphVersion.count, LlmCall.count]
  end

  test "le même PDF sans graphe abouti (traitement interrompu) ne bloque pas l'import" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    sha = @source.corpus_versions.first.source_sha256
    stuck = building_graph!(sealed_corpus!(@target, sha: sha))

    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    graph = @target.reload.active_graph_version
    assert_equal stats[:graph_version_id], graph.id
    assert_equal "finalized", graph.status
    assert_equal "building", stuck.reload.status, "l'ancien graphe n'est pas modifié"
    assert_empty Roman::Integrity.problems
  end

  test "le livre cible a déjà un graphe actif : il le garde, le graphe importé reste candidat" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    other_pdf = TinyPdf.write(Rails.root.join("tmp/roman_test_#{SecureRandom.hex(4)}.pdf").to_s,
                              [["I", "UN AUTRE ROMAN", "", *RomanAiTestHelper::PAGE]])
    Roman::Pipeline.process!(book: @target, pdf_path: other_pdf)
    previous = @target.reload.active_graph_version
    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    assert_equal "finalized/candidate", stats[:graph]
    assert_equal previous, @target.reload.active_graph_version
  ensure
    FileUtils.rm_f(other_pdf) if other_pdf
  end

  test "un prédicat absent de la base cible bloque l'import avant toute écriture" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    data = JSON.parse(Zlib::GzipReader.open(@file, &:read))
    data["predicates"] << { "code" => "inconnu" }
    Zlib::GzipWriter.open(@file) { |gz| gz.write(JSON.generate(data)) }
    assert_no_difference -> { CorpusVersion.count } do
      error = assert_raises(Roman::Transfer::Error) { Roman::Transfer::Importer.call(path: @file, book: @target) }
      assert_match(/prédicats absents : inconnu/, error.message)
    end
  end
end
