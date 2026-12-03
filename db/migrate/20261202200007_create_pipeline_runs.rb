# `pipeline_runs` : une exécution du pipeline sur une version de corpus.
#  - kind = 'ingestion'   : produit une version de corpus (texte, chunks, embeddings)
#  - kind = 'graph_build' : produit une version de graphe (KG)
# Statuts (K5) : running, paused (reprenable), succeeded, failed, cancelled (finaux).
# Pas de failed_at (P2) : un run terminé a finished_at ET un statut final, sans ambiguïté.
class CreatePipelineRuns < ActiveRecord::Migration[8.1]
  def change
    create_table :pipeline_runs do |t|
      t.bigint :book_id, null: false
      t.bigint :corpus_version_id, null: false
      t.string :kind, null: false
      t.string :status, null: false, default: "running"
      t.jsonb :ai_config, null: false, default: {} # instantané de la configuration IA (modèles, tarifs, prompts)
      t.string :generation_model
      t.string :embedding_model
      t.string :prompt_version
      t.string :prompt_sha256
      t.integer :chunks_expected
      t.string :pause_reason
      t.datetime :paused_at
      t.text :error_message
      t.datetime :started_at, null: false
      t.datetime :finished_at
      t.timestamps

      t.index [:corpus_version_id, :id], unique: true
      t.index [:corpus_version_id, :id, :kind], unique: true
      t.index [:corpus_version_id, :kind], unique: true, where: "status IN ('running', 'paused')",
              name: "index_pipeline_runs_one_open_per_kind"

      t.check_constraint "kind IN ('ingestion', 'graph_build')", name: "pipeline_runs_kind_values"
      t.check_constraint "status IN ('running', 'paused', 'succeeded', 'failed', 'cancelled')",
                         name: "pipeline_runs_status_values"
      t.check_constraint "(status IN ('running', 'paused')) = (finished_at IS NULL)",
                         name: "pipeline_runs_finished_iff_closed"
      t.check_constraint "finished_at IS NULL OR finished_at >= started_at", name: "pipeline_runs_chronology"
      t.check_constraint "(status = 'paused') = (paused_at IS NOT NULL)", name: "pipeline_runs_paused_at"
      t.check_constraint "status <> 'paused' OR pause_reason IN ('budget', 'manual', 'error')",
                         name: "pipeline_runs_pause_reason"
      t.check_constraint "status NOT IN ('failed', 'cancelled') OR error_message IS NOT NULL",
                         name: "pipeline_runs_failure_has_error"
      t.check_constraint "chunks_expected IS NULL OR chunks_expected >= 0", name: "pipeline_runs_chunks_expected"
      t.check_constraint "prompt_sha256 IS NULL OR prompt_sha256 ~ '^[0-9a-f]{64}$'",
                         name: "pipeline_runs_prompt_sha256_format"
      t.check_constraint <<~SQL.squish, name: "pipeline_runs_graph_build_has_prompt"
        kind <> 'graph_build' OR (generation_model IS NOT NULL AND prompt_version IS NOT NULL AND prompt_sha256 IS NOT NULL)
      SQL
    end

    # Le run appartient à une version de corpus du même livre. Sans cascade (traçabilité).
    add_foreign_key :pipeline_runs, :corpus_versions,
                    column: [:book_id, :corpus_version_id], primary_key: [:book_id, :id],
                    name: "fk_pipeline_runs_corpus_version"
  end
end
