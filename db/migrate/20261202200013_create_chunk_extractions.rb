# `chunk_extractions` : résultat de l'extraction du graphe pour UN micro-chunk dans UNE
# version de graphe. `result` conserve la sortie validée (rejouer la consolidation sans LLM).
# La FK composite vers graph_versions garantit que corpus_version_id et pipeline_run_id sont
# ceux du graphe ; celle vers chunks, que le chunk est un MICRO-chunk de ce corpus.
class CreateChunkExtractions < ActiveRecord::Migration[8.1]
  def change
    create_table :chunk_extractions do |t|
      t.bigint :graph_version_id, null: false
      t.bigint :corpus_version_id, null: false
      t.bigint :pipeline_run_id, null: false
      t.bigint :chunk_id, null: false
      t.string :chunk_level, null: false, default: "micro"
      t.bigint :llm_call_id
      t.string :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.jsonb :result
      t.text :error_message
      t.datetime :processed_at
      t.timestamps

      t.index [:graph_version_id, :chunk_id], unique: true
      t.index [:graph_version_id, :id, :chunk_id], unique: true, name: "index_chunk_extractions_on_graph_id_chunk"
      t.index [:graph_version_id, :status]
      t.index :chunk_id
      t.index :llm_call_id

      t.check_constraint "chunk_level = 'micro'", name: "chunk_extractions_micro_only"
      t.check_constraint "status IN ('pending', 'processing', 'succeeded', 'skipped', 'failed')",
                         name: "chunk_extractions_status_values"
      t.check_constraint "attempts >= 0", name: "chunk_extractions_attempts"
      t.check_constraint "status <> 'succeeded' OR result IS NOT NULL", name: "chunk_extractions_succeeded_has_result"
      t.check_constraint "status <> 'failed' OR error_message IS NOT NULL", name: "chunk_extractions_failed_has_error"
    end

    add_foreign_key :chunk_extractions, :graph_versions,
                    column: [:graph_version_id, :corpus_version_id, :pipeline_run_id],
                    primary_key: [:id, :corpus_version_id, :pipeline_run_id],
                    name: "fk_chunk_extractions_graph_version"
    add_foreign_key :chunk_extractions, :chunks,
                    column: [:corpus_version_id, :chunk_id, :chunk_level],
                    primary_key: [:corpus_version_id, :id, :level],
                    name: "fk_chunk_extractions_chunk"
    add_foreign_key :chunk_extractions, :llm_calls,
                    column: [:pipeline_run_id, :llm_call_id], primary_key: [:pipeline_run_id, :id],
                    name: "fk_chunk_extractions_llm_call"
  end
end
