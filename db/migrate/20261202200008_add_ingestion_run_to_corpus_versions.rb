# K6 — dépendance circulaire corpus_versions <-> pipeline_runs, résolue sans contrainte différée.
# Ordre d'écriture à l'exécution (une transaction) :
#   1. INSERT corpus_versions (status 'importing', pipeline_run_id NULL)
#   2. INSERT pipeline_runs   (kind 'ingestion', corpus_version_id = la version)
#   3. UPDATE corpus_versions SET pipeline_run_id = le run
# La FK composite (id, pipeline_run_id, run_kind) garantit que le run référencé est bien
# un run d'INGESTION de CETTE version. Seule une version naissante (ou en échec avant
# la création de son run) peut ne pas avoir de run.
class AddIngestionRunToCorpusVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :corpus_versions, :pipeline_run_id, :bigint
    add_column :corpus_versions, :run_kind, :string, null: false, default: "ingestion"
    add_index :corpus_versions, :pipeline_run_id, unique: true

    add_check_constraint :corpus_versions, "run_kind = 'ingestion'", name: "corpus_versions_run_kind"
    add_check_constraint :corpus_versions, "status IN ('importing', 'failed') OR pipeline_run_id IS NOT NULL",
                         name: "corpus_versions_has_ingestion_run"

    add_foreign_key :corpus_versions, :pipeline_runs,
                    column: [:id, :pipeline_run_id, :run_kind],
                    primary_key: [:corpus_version_id, :id, :kind],
                    name: "fk_corpus_versions_ingestion_run"
  end
end
