require "test_helper"

# Parcours complet SANS intervention : PDF -> corpus -> embeddings -> graphe -> activation.
class Roman::PipelineTest < ActiveSupport::TestCase
  setup { @book = roman_book! }

  def process!(**options) = Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path, **options)

  test "un nouveau PDF devient un graphe finalisé et actif" do
    result = process!
    graph = result.graph_version.reload
    assert_equal :ready, result.status
    assert_equal "sealed", result.corpus_version.reload.status
    assert_equal %w[finalized active], [graph.status, graph.activation_state]
    assert_equal graph, @book.reload.active_graph_version
    assert_equal result.corpus_version.chunks.micro.count, graph.chunk_extractions.where(status: "succeeded").count

    fogg = graph.entities.find_by!(name: "Phileas Fogg")
    assert_includes fogg.entity_aliases.pluck(:normalized_alias), "fogg"
    assert_equal 1, graph.entities.where(normalized_name: "phileas fogg").count, "une seule entité après fusion"
    relation = graph.relations.joins(:predicate).find_by!(predicates: { code: "accompagne" })
    assert_equal ["Passepartout", "Phileas Fogg"], [relation.subject_entity.name, relation.object_entity.name]
    assert relation.relation_evidences.count >= 2
    assert_operator relation.score_corroboration, :>, 25
    assert relation.relation_evidences.all? { |e| e.chunk.content[e.start_char...e.end_char] == e.quote }
    assert EntityMention.where(graph_version: graph).all? { |m| m.chunk.content[m.start_char...m.end_char] == m.surface_text }
    assert_empty Roman::Integrity.problems
  end

  test "PDF scanné (aucun texte) : la version de corpus est marquée échouée, sans appel IA ni scellement" do
    path = TinyPdf.write(Rails.root.join("tmp/roman_scan_#{SecureRandom.hex(4)}.pdf").to_s, [[], []])
    error = assert_raises(Roman::Pipeline::NoText) { Roman::Pipeline.process!(book: @book, pdf_path: path) }
    assert_equal Roman::Pipeline::NO_TEXT_MESSAGE, error.message

    corpus = @book.corpus_versions.sole
    assert_equal ["failed", Roman::Pipeline::NO_TEXT_MESSAGE], [corpus.status, corpus.error_message]
    assert_equal "failed", corpus.ingestion_run.status
    assert_equal 0, @fake_ai.calls.values.sum

    analysis = Roman::ReaderAnalysis.new(@book)
    assert_equal :failed, analysis.status
    assert_not analysis.resumable?, "une reprise échouerait de la même façon"
    assert_equal Roman::Pipeline::NO_TEXT_MESSAGE, analysis.problem_message
  ensure
    File.delete(path) if path && File.exist?(path)
  end

  test "relancer un livre déjà traité ne refait (et ne repaie) rien" do
    first = process!
    calls = @fake_ai.calls.dup
    assert_no_difference %w[CorpusVersion.count GraphVersion.count LlmCall.count AiSpendEntry.count] do
      second = process!
      assert_equal first.graph_version, second.graph_version
    end
    assert_equal calls, @fake_ai.calls
  end

  test "essai partiel (LIMIT) puis reprise jusqu'au graphe actif" do
    partial = process!(extraction_limit: 2)
    assert_equal :partial, partial.status
    assert_equal "building", partial.graph_version.reload.status
    assert_nil @book.reload.active_graph_version
    assert_equal 2, @fake_ai.calls[:extraction]

    final = process!
    assert_equal :ready, final.status
    assert_equal partial.graph_version, final.graph_version
    assert_equal final.corpus_version.chunks.micro.count, @fake_ai.calls[:extraction]
  end

  test "un livre qui a déjà un graphe actif le garde : le nouveau reste candidat" do
    previous, = finalized_graph!(@book)
    previous.activate!
    result = process!
    assert_equal "candidate", result.graph_version.reload.activation_state
    assert_equal previous, @book.reload.active_graph_version
  end

  test "budget épuisé pendant l'extraction : arrêt propre, reprise possible ensuite" do
    process!(extraction_limit: 0)
    AiBudget.current.update_columns(cap_usd: AiBudget.current.spent_usd + 0.000001)
    assert_raises(AiBudget::Exceeded) { process! }
    graph = @book.graph_versions.sole
    assert_equal "building", graph.status
    assert_equal 0, graph.chunk_extractions.where(status: %w[processing failed]).count
  end

  test "graphe abandonné (changement de modèle) : conservé, et un nouveau graphe est construit" do
    partial = process!(extraction_limit: 1)
    partial.graph_version.discard!("changement de modèle")
    assert_equal "discarded", partial.graph_version.reload.status
    assert_equal "cancelled", partial.graph_version.pipeline_run.reload.status
    result = process!
    assert_equal :ready, result.status
    assert_not_equal partial.graph_version, result.graph_version
  end
end
