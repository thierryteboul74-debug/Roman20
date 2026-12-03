# Budget IA de campagne (F5 / K4 / K7).
#  - ai_budgets       : un plafond (cap_usd) et deux compteurs (reserved_usd, spent_usd) mis à jour
#                       par UPDATE conditionnel atomique (voir AiBudget#reserve!).
#  - ai_spend_entries : une ligne par appel (ou lot Batch) : réservation, puis règlement au coût réel.
#                       Immuable une fois réglée (migration 22). Corrections = écritures compensatoires.
# chat_id / message_id sont des références D'AUDIT sans clé étrangère : le registre des dépenses
# doit survivre à la suppression d'une conversation (fonctionnalité existante de l'équipe).
class CreateAiBudgetsAndSpendEntries < ActiveRecord::Migration[8.1]
  PURPOSES = %w[embedding kg_extraction kg_consolidation evaluation_judge rerank chat_answer query_embedding].freeze

  def change
    create_table :ai_budgets do |t|
      t.string :code, null: false
      t.decimal :cap_usd, precision: 10, scale: 4, null: false
      t.decimal :reserved_usd, precision: 12, scale: 6, null: false, default: 0
      t.decimal :spent_usd, precision: 12, scale: 6, null: false, default: 0
      t.decimal :safety_margin, precision: 4, scale: 3, null: false, default: 0.03
      t.string :status, null: false, default: "open"
      t.text :notes
      t.timestamps

      t.index :code, unique: true
      t.check_constraint "cap_usd >= 0 AND reserved_usd >= 0 AND spent_usd >= 0", name: "ai_budgets_amounts"
      t.check_constraint "safety_margin >= 0 AND safety_margin < 1", name: "ai_budgets_margin"
      t.check_constraint "status IN ('open', 'exhausted', 'closed')", name: "ai_budgets_status_values"
    end

    create_table :ai_spend_entries do |t|
      t.references :ai_budget, null: false, foreign_key: true, index: false
      t.string :idempotency_key, null: false
      t.string :entry_kind, null: false, default: "charge"
      t.bigint :adjusts_entry_id
      t.string :scope, null: false
      t.string :purpose, null: false
      t.string :provider, null: false
      t.string :model, null: false
      t.boolean :use_batch, null: false, default: false
      t.string :status, null: false, default: "reserved"
      t.decimal :reserved_usd, precision: 12, scale: 6, null: false
      t.decimal :actual_usd, precision: 12, scale: 6
      t.decimal :price_input_per_mtok, precision: 10, scale: 4, null: false
      t.decimal :price_output_per_mtok, precision: 10, scale: 4, null: false
      t.decimal :price_cache_read_per_mtok, precision: 10, scale: 4
      t.decimal :batch_multiplier, precision: 4, scale: 3, null: false, default: 1
      t.string :pricing_version, null: false
      t.string :pricing_source, null: false
      t.integer :est_input_tokens, null: false
      t.integer :est_output_tokens, null: false
      t.integer :input_tokens
      t.integer :output_tokens
      t.integer :cache_read_tokens
      t.integer :cache_write_tokens
      t.string :provider_request_id
      t.string :error_code
      t.bigint :pipeline_run_id
      t.bigint :llm_call_id
      t.bigint :chat_id       # référence d'audit, sans FK (voir en-tête)
      t.bigint :message_id    # référence d'audit, sans FK
      t.text :adjustment_reason
      t.datetime :reserved_at, null: false
      t.datetime :settled_at
      t.timestamps

      t.index :idempotency_key, unique: true
      t.index [:ai_budget_id, :status]
      t.index :reserved_at, where: "status = 'reserved'", name: "index_ai_spend_entries_reserved_age"
      t.index [:provider, :provider_request_id], unique: true, where: "provider_request_id IS NOT NULL",
                                                 name: "index_ai_spend_entries_provider_request"
      t.index :pipeline_run_id, where: "pipeline_run_id IS NOT NULL"
      t.index :message_id, where: "message_id IS NOT NULL"
      t.index :adjusts_entry_id, where: "adjusts_entry_id IS NOT NULL"

      t.check_constraint "status IN ('reserved', 'settled', 'released', 'unknown')", name: "ase_status_values"
      t.check_constraint "entry_kind IN ('charge', 'adjustment')", name: "ase_kind_values"
      t.check_constraint "scope IN ('pipeline', 'conversation')", name: "ase_scope_values"
      t.check_constraint "purpose IN (#{PURPOSES.map { |p| "'#{p}'" }.join(', ')})", name: "ase_purpose_values"
      t.check_constraint <<~SQL.squish, name: "ase_scope_purpose"
           (scope = 'pipeline' AND purpose IN ('embedding', 'kg_extraction', 'kg_consolidation', 'evaluation_judge')
                               AND pipeline_run_id IS NOT NULL)
        OR (scope = 'conversation' AND purpose IN ('rerank', 'chat_answer', 'query_embedding') AND chat_id IS NOT NULL)
      SQL
      t.check_constraint "status <> 'settled' OR (actual_usd IS NOT NULL AND settled_at IS NOT NULL)",
                         name: "ase_settled_has_actual"
      t.check_constraint "status <> 'reserved' OR actual_usd IS NULL", name: "ase_reserved_no_actual"
      t.check_constraint "entry_kind <> 'charge' OR (reserved_usd >= 0 AND (actual_usd IS NULL OR actual_usd >= 0))",
                         name: "ase_charge_amounts"
      t.check_constraint <<~SQL.squish, name: "ase_adjustment_shape"
        entry_kind <> 'adjustment' OR (adjusts_entry_id IS NOT NULL AND adjustment_reason IS NOT NULL
          AND status = 'settled' AND reserved_usd = 0)
      SQL
      t.check_constraint <<~SQL.squish, name: "ase_tokens_positive"
        est_input_tokens >= 0 AND est_output_tokens >= 0
        AND coalesce(input_tokens, 0) >= 0 AND coalesce(output_tokens, 0) >= 0
      SQL
    end

    add_foreign_key :ai_spend_entries, :ai_spend_entries, column: :adjusts_entry_id, name: "fk_ai_spend_entries_adjusts"
    add_foreign_key :ai_spend_entries, :pipeline_runs, column: :pipeline_run_id, name: "fk_ai_spend_entries_pipeline_run"
    add_foreign_key :ai_spend_entries, :llm_calls, column: :llm_call_id, name: "fk_ai_spend_entries_llm_call"
  end
end
