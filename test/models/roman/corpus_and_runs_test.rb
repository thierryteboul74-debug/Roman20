require "test_helper"

# K5 (statuts et transitions) et K6 (ordre corpus <-> run d'ingestion) ; P2 (pas de failed_at).
class Roman::CorpusAndRunsTest < ActiveSupport::TestCase
  test "K6 : une ingestion crée la version puis son run, liés par la FK composite" do
    corpus = CorpusVersion.start_ingestion!(book: roman_book!, source_filename: "a.pdf", source_sha256: "b" * 64)
    assert_equal "ingestion", corpus.ingestion_run.kind
    assert_equal corpus.id, corpus.ingestion_run.corpus_version_id
    assert_equal 1, corpus.version
  end

  test "K6 : le run d'ingestion doit être un run d'INGESTION de cette version" do
    corpus = sealed_corpus!
    graph = building_graph!(corpus)
    other = CorpusVersion.create!(book: corpus.book, version: 2, source_filename: "b.pdf", source_sha256: "c" * 64)
    assert_db_rejects(/fk_corpus_versions_ingestion_run/) do
      CorpusVersion.where(id: other.id).update_all(pipeline_run_id: graph.pipeline_run_id)
    end
  end

  test "K6 : seule une version naissante ou en échec peut ne pas avoir de run" do
    corpus = CorpusVersion.create!(book: roman_book!, version: 1, source_filename: "a.pdf", source_sha256: "d" * 64)
    assert_db_rejects(/corpus_versions_has_ingestion_run/) { corpus.update_columns(status: "chunking") }
  end

  test "scellement : refusé tant qu'un micro-chunk n'a pas d'embedding" do
    corpus = sealed_corpus!(seal: false)
    corpus.chunks.micro.first.update!(embedding: nil, embedded_at: nil)
    assert_db_rejects(/micro-chunk sans embedding/) { corpus.seal! }
  end

  test "scellement : gèle chapitres, chunks et embeddings ; clôt le run d'ingestion" do
    corpus = sealed_corpus!
    assert_equal "sealed", corpus.status
    assert_equal "succeeded", corpus.ingestion_run.status
    chunk = corpus.chunks.micro.first
    assert_raises(ActiveRecord::ReadOnlyRecord) { chunk.update!(content: "x") }
    assert_db_rejects(/est sealed : UPDATE interdit sur chunks/) { Chunk.where(id: chunk.id).update_all(embedding: nil, embedded_at: nil) }
    assert_db_rejects(/est sealed : DELETE interdit sur chapters/) { Chapter.where(corpus_version: corpus).delete_all }
    assert_db_rejects(/est sealed : INSERT interdit sur chunks/) do
      Chunk.insert_all([{ corpus_version_id: corpus.id, level: "macro", position: 9, content: "x", start_char: 0, end_char: 1,
                          created_at: Time.current, updated_at: Time.current }])
    end
    assert_db_rejects(/modification interdite/) { CorpusVersion.where(id: corpus.id).update_all(language: "en") }
    assert_db_rejects(/suppression interdite/) { CorpusVersion.where(id: corpus.id).delete_all }
  end

  test "K5 corpus : transitions interdites refusées" do
    corpus = CorpusVersion.start_ingestion!(book: roman_book!, source_filename: "a.pdf", source_sha256: "e" * 64)
    assert_db_rejects(/transition importing -> embedding interdite/) { corpus.update_columns(status: "embedding") }
    corpus.fail!("PDF illisible")
    assert_equal "failed", corpus.reload.status
    assert_equal "failed", corpus.ingestion_run.reload.status
    assert_db_rejects(/est failed : modification interdite/) { corpus.update_columns(status: "chunking") }
  end

  test "K5 runs : paused <-> running, puis figé une fois terminé (P2 : finished_at + statut)" do
    run = sealed_corpus!(seal: false).ingestion_run
    run.pause!("budget")
    assert_nil run.finished_at
    assert_db_rejects(/pipeline_runs_pause_reason/) { run.update_columns(pause_reason: "autre") }
    run.resume!
    run.fail!("erreur fournisseur")
    assert_equal %w[failed], [run.reload.status]
    assert run.finished_at.present?
    assert_raises(ActiveRecord::ReadOnlyRecord) { run.update!(error_message: "x") }
    assert_db_rejects(/terminé \(failed\) : modification interdite/) { PipelineRun.where(id: run.id).update_all(status: "running") }
    assert_db_rejects(/suppression du pipeline_run/) { PipelineRun.where(id: run.id).delete_all }
    assert_db_rejects(/pipeline_runs_finished_iff_closed/) do
      PipelineRun.create!(book: run.book, corpus_version: run.corpus_version, kind: "graph_build", generation_model: "m",
                          prompt_version: "v", prompt_sha256: "a" * 64, started_at: Time.current, finished_at: Time.current)
    end
  end

  test "K5 runs : un seul run ouvert par version et par type" do
    corpus = sealed_corpus!
    building_graph!(corpus)
    assert_db_rejects(/index_pipeline_runs_one_open_per_kind/) { building_graph!(corpus) }
  end

  test "llm_calls : in_flight -> succeeded une fois, puis figé ; sortie brute obligatoire" do
    graph = building_graph!(sealed_corpus!)
    call = LlmCall.create!(corpus_version: graph.corpus_version, pipeline_run: graph.pipeline_run, purpose: "kg_extraction",
                           provider: "openai", model: "gpt-4o-mini", request_sha256: "f" * 64)
    assert_db_rejects(/llm_calls_keeps_raw_output/) { LlmCall.where(id: call.id).update_all(status: "succeeded") }
    call.succeed!(response: "{\"entities\":[]}", input_tokens: 10, output_tokens: 3, cost_usd: 0.000003)
    assert_db_rejects(/transition succeeded -> failed interdite/) { LlmCall.where(id: call.id).update_all(status: "failed") }
    assert_db_rejects(/suppression du llm_call/) { LlmCall.where(id: call.id).delete_all }
  end
end
