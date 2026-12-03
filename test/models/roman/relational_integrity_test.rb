require "test_helper"

# Contraintes relationnelles (4.2 §10.4) : cohérence livre / corpus / graphe / extraction / chunk.
class Roman::RelationalIntegrityTest < ActiveSupport::TestCase
  setup do
    @graph = building_graph!(sealed_corpus!)
    @data = populate_graph!(@graph)
    @other_graph = building_graph!(sealed_corpus!)
    @other_data = populate_graph!(@other_graph)
  end

  test "P2 : une extraction ne porte que sur un MICRO-chunk du corpus de son graphe" do
    meso = @graph.corpus_version.chunks.meso.first
    assert_db_rejects(/fk_chunk_extractions_chunk/) { ChunkExtraction.create!(graph_version: @graph, chunk: meso, status: "pending") }
    foreign_micro = @other_graph.corpus_version.chunks.micro.first
    assert_db_rejects(/fk_chunk_extractions_chunk/) { ChunkExtraction.create!(graph_version: @graph, chunk: foreign_micro, status: "pending") }
  end

  test "P2-bis : l'appel LLM d'une extraction vient du même run" do
    assert_db_rejects(/fk_chunk_extractions_llm_call/) do
      ChunkExtraction.where(id: @data[:extractions].first.id).update_all(llm_call_id: @other_data[:extractions].first.llm_call_id)
    end
  end

  test "P3/P4 : une mention référence une entité et une extraction du MÊME graphe, et le chunk de l'extraction" do
    assert_db_rejects(/fk_entity_mentions_entity/) do
      EntityMention.create!(graph_version: @graph, entity: @other_data[:fogg], chunk_extraction: @data[:extractions][0],
                            chunk: @data[:micros][0], surface_text: "Fogg", start_char: 8, end_char: 12)
    end
    assert_db_rejects(/fk_entity_mentions_extraction/) do
      EntityMention.create!(graph_version: @graph, entity: @data[:fogg], chunk_extraction: @data[:extractions][0],
                            chunk: @data[:micros][1], surface_text: "Fogg", start_char: 8, end_char: 12)
    end
  end

  test "P5/P6/P7 : relation et preuves dans un seul graphe" do
    assert_db_rejects(/fk_relations_object/) do
      Relation.create!(graph_version: @graph, subject_entity: @data[:fogg], predicate: predicate!("rencontre"),
                       object_entity: @other_data[:fogg], assertion_type: "explicit", score_evidence_nature: 1,
                       score_evidence_quality: 1, score_corroboration: 1, score_extraction: 1)
    end
    assert_db_rejects(/fk_relation_evidences_extraction/) do
      RelationEvidence.create!(graph_version: @graph, relation: @data[:relation], chunk_extraction: @other_data[:extractions][1],
                               chunk: @other_data[:micros][1], quote: "x", start_char: 0, end_char: 1,
                               assertion_type: "explicit", quality_score: 1, extraction_confidence: 1)
    end
  end

  test "P1 : le livre d'un graphe est celui de son corpus ; le run est un graph_build de ce corpus" do
    assert_db_rejects(/identité d'une graph_version immuable/) do
      GraphVersion.where(id: @graph.id).update_all(book_id: @other_graph.book_id)
    end
    corpus = @other_graph.corpus_version
    @other_graph.start_consolidation!
    @other_graph.finalize!
    free_run = PipelineRun.create!(book: corpus.book, corpus_version: corpus, kind: "graph_build", generation_model: "m",
                                   prompt_version: "v", prompt_sha256: "b" * 64, started_at: Time.current)
    assert_db_rejects(/fk_graph_versions_corpus_version/) do
      GraphVersion.insert_all([{ book_id: @graph.book_id, corpus_version_id: corpus.id, pipeline_run_id: free_run.id,
                                 extraction_model: "m", prompt_version: "v", prompt_sha256: "b" * 64,
                                 created_at: Time.current, updated_at: Time.current }])
    end
    assert_db_rejects(/fk_graph_versions_pipeline_run|identité/) do
      GraphVersion.create!(book: @graph.book, corpus_version: @graph.corpus_version, pipeline_run: @graph.corpus_version.ingestion_run,
                           extraction_model: "m", prompt_version: "v", prompt_sha256: "a" * 64)
    end
  end

  test "P11 : la hiérarchie macro > méso > micro est garantie" do
    corpus = sealed_corpus!(seal: false)
    macro = corpus.chunks.macro.first
    assert_db_rejects(/fk_chunks_parent/) do
      Chunk.insert_all([{ corpus_version_id: corpus.id, level: "micro", parent_id: macro.id, parent_level: "meso",
                          position: 9, content: "x", start_char: 0, end_char: 1, created_at: Time.current, updated_at: Time.current }])
    end
    assert_db_rejects(/chunks_embedding_micro_only/) do
      Chunk.where(id: macro.id).update_all(embedding: vector_for(0).to_s, embedded_at: Time.current)
    end
  end

  test "P10 : une source de réponse appartient au livre de la conversation ; une source citée est indestructible" do
    @graph.start_consolidation!
    @graph.finalize!
    user = User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    chat = Chat.create!(book: @graph.book, user: user, title: "Questions")
    answer = chat.messages.create!(role: "assistant", content: "Passepartout est le domestique de Fogg.")
    source = MessageSource.create!(message: answer, graph_version: @graph, source_type: "relation", relation: @data[:relation], rank: 1)
    assert_equal @graph.corpus_version_id, source.corpus_version_id
    assert_db_rejects(/fk_message_sources_graph_version/) do
      MessageSource.create!(message: answer, graph_version: @other_graph, source_type: "chunk",
                            chunk: @other_data[:micros][0], rank: 2)
    end
    assert_db_rejects(/fk_message_sources_chunk/) do
      MessageSource.create!(message: answer, graph_version: @graph, corpus_version_id: @graph.corpus_version_id,
                            source_type: "chunk", chunk_id: @other_data[:micros][0].id, rank: 3)
    end
    chat.destroy!
    assert_not MessageSource.exists?(source.id)
    assert Relation.exists?(@data[:relation].id)
  end

  test "un livre qui a un corpus n'est pas supprimable implicitement" do
    assert_not @graph.book.destroy
    assert Book.exists?(@graph.book_id)
  end
end
