# `graph_versions` : un Knowledge Graph construit par UN run 'graph_build' sur UNE version de
# corpus scellée.
#
# Deux axes indépendants :
#  - status (construction)   : building -> consolidating -> finalized (ou failed / discarded)
#  - activation_state (P1)   : candidate -> active -> archived (-> active à nouveau)
#      candidate = finalisé (ou en construction), jamais mis en service
#      active    = graphe interrogé par le chatbot pour ce livre (un seul par livre)
#      archived  = a été actif, ne l'est plus
#    Un graphe finalisé inactif n'est donc PAS automatiquement « archivé » : il peut être candidat.
# Après finalisation, seuls activation_state / activated_at / deactivated_at peuvent changer
# (triggers de la migration 22). Aucune suppression pendant le MVP (P3).
class CreateGraphVersions < ActiveRecord::Migration[8.1]
  def change
    create_table :graph_versions do |t|
      t.bigint :book_id, null: false
      t.bigint :corpus_version_id, null: false
      t.bigint :pipeline_run_id, null: false
      t.string :run_kind, null: false, default: "graph_build"
      t.string :status, null: false, default: "building"
      t.string :activation_state, null: false, default: "candidate"
      t.datetime :activated_at
      t.datetime :deactivated_at
      t.string :extraction_model, null: false
      t.string :consolidation_model
      t.string :prompt_version, null: false
      t.string :prompt_sha256, null: false
      t.text :error_message
      t.datetime :finalized_at
      t.timestamps

      t.index :pipeline_run_id, unique: true # 1 run <-> 1 graphe
      t.index [:id, :corpus_version_id, :pipeline_run_id], unique: true, name: "index_graph_versions_on_id_corpus_run"
      t.index [:book_id, :id, :corpus_version_id], unique: true, name: "index_graph_versions_on_book_id_corpus"
      t.index :book_id, unique: true, where: "activation_state = 'active'", name: "index_graph_versions_one_active_per_book"
      t.index :corpus_version_id

      t.check_constraint "run_kind = 'graph_build'", name: "graph_versions_run_kind"
      t.check_constraint "status IN ('building', 'consolidating', 'finalized', 'failed', 'discarded')",
                         name: "graph_versions_status_values"
      t.check_constraint "activation_state IN ('candidate', 'active', 'archived')",
                         name: "graph_versions_activation_values"
      t.check_constraint "status = 'finalized' OR activation_state = 'candidate'",
                         name: "graph_versions_only_finalized_can_be_activated"
      t.check_constraint "activation_state <> 'active' OR activated_at IS NOT NULL",
                         name: "graph_versions_active_has_date"
      t.check_constraint "activation_state <> 'archived' OR (activated_at IS NOT NULL AND deactivated_at IS NOT NULL)",
                         name: "graph_versions_archived_has_dates"
      t.check_constraint "status <> 'finalized' OR finalized_at IS NOT NULL", name: "graph_versions_finalized_at"
      t.check_constraint "status NOT IN ('failed', 'discarded') OR error_message IS NOT NULL",
                         name: "graph_versions_failure_has_error"
      t.check_constraint "prompt_sha256 ~ '^[0-9a-f]{64}$'", name: "graph_versions_prompt_sha256_format"
    end

    add_foreign_key :graph_versions, :corpus_versions,
                    column: [:book_id, :corpus_version_id], primary_key: [:book_id, :id],
                    name: "fk_graph_versions_corpus_version"
    add_foreign_key :graph_versions, :pipeline_runs,
                    column: [:corpus_version_id, :pipeline_run_id, :run_kind],
                    primary_key: [:corpus_version_id, :id, :kind],
                    name: "fk_graph_versions_pipeline_run"
  end
end
