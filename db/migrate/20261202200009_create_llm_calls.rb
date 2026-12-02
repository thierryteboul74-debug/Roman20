# `llm_calls` : chaque appel API du pipeline (embeddings, extraction, consolidation), avec la
# SORTIE BRUTE (conservée intégralement pendant le MVP). Statut in_flight tant que l'appel
# n'est pas terminé, puis succeeded / failed : la ligne devient alors immuable (migration 22).
# Les appels du chatbot sont tracés par RubyLLM (messages, ruby_llm_usages) et par ai_spend_entries.
class CreateLlmCalls < ActiveRecord::Migration[8.1]
  def change
    create_table :llm_calls do |t|
      t.bigint :corpus_version_id, null: false
      t.bigint :pipeline_run_id, null: false
      t.string :purpose, null: false
      t.string :provider, null: false
      t.string :model, null: false
      t.string :status, null: false, default: "in_flight"
      t.jsonb :request, null: false, default: {}
      t.string :request_sha256, null: false
      t.text :response
      t.string :response_sha256
      t.string :finish_reason
      t.integer :http_status
      t.integer :input_tokens
      t.integer :output_tokens
      t.integer :cache_read_tokens
      t.integer :duration_ms
      t.decimal :cost_usd, precision: 12, scale: 6
      t.text :error_message
      t.timestamps

      t.index [:pipeline_run_id, :id], unique: true # cible de la FK composite de chunk_extractions
      t.index [:pipeline_run_id, :status]
      t.index :request_sha256 # rejouer un traitement sans rappeler l'API

      t.check_constraint "purpose IN ('embedding', 'kg_extraction', 'kg_consolidation')", name: "llm_calls_purpose_values"
      t.check_constraint "status IN ('in_flight', 'succeeded', 'failed')", name: "llm_calls_status_values"
      t.check_constraint "status <> 'failed' OR error_message IS NOT NULL", name: "llm_calls_failed_has_error"
      t.check_constraint "purpose = 'embedding' OR status <> 'succeeded' OR response IS NOT NULL",
                         name: "llm_calls_keeps_raw_output"
      t.check_constraint "request_sha256 ~ '^[0-9a-f]{64}$'", name: "llm_calls_request_sha256_format"
      t.check_constraint "response_sha256 IS NULL OR response_sha256 ~ '^[0-9a-f]{64}$'",
                         name: "llm_calls_response_sha256_format"
      t.check_constraint <<~SQL.squish, name: "llm_calls_counters"
        coalesce(input_tokens, 0) >= 0 AND coalesce(output_tokens, 0) >= 0
        AND coalesce(cache_read_tokens, 0) >= 0 AND coalesce(duration_ms, 0) >= 0 AND coalesce(cost_usd, 0) >= 0
      SQL
    end

    add_foreign_key :llm_calls, :pipeline_runs,
                    column: [:corpus_version_id, :pipeline_run_id], primary_key: [:corpus_version_id, :id],
                    name: "fk_llm_calls_pipeline_run"
  end
end
