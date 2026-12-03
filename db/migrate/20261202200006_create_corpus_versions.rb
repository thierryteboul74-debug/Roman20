# `corpus_versions` : une VERSION DU CORPUS d'un livre = un import de PDF, avec son texte,
# ses chapitres, ses chunks et ses embeddings. Une version SCELLÉE ne change plus jamais
# (triggers de la migration 22). Le PDF est attaché par Active Storage (has_one_attached :pdf).
# La référence au run d'ingestion est ajoutée par la migration 08 (dépendance circulaire, K6).
class CreateCorpusVersions < ActiveRecord::Migration[8.1]
  STATUSES = %w[importing chunking embedding sealed failed].freeze

  def change
    create_table :corpus_versions do |t|
      # Pas de cascade depuis books : un corpus ne disparaît jamais implicitement.
      t.references :book, null: false, foreign_key: true, index: false
      t.integer :version, null: false
      t.string :status, null: false, default: "importing"
      t.string :source_filename, null: false
      t.string :source_sha256, null: false
      t.string :language, null: false, default: "fr"
      t.text :content # texte nettoyé de référence ; toutes les positions s'y rapportent
      t.string :extractor_version
      t.string :chunker_version
      t.string :embedding_provider
      t.string :embedding_model
      t.integer :embedding_dimensions
      t.text :error_message
      t.datetime :sealed_at
      t.timestamps

      t.index [:book_id, :version], unique: true
      t.index [:book_id, :id], unique: true # cible des FK composites

      t.check_constraint "version >= 1", name: "corpus_versions_version_positive"
      t.check_constraint "source_sha256 ~ '^[0-9a-f]{64}$'", name: "corpus_versions_sha256_format"
      t.check_constraint "status IN (#{STATUSES.map { |s| "'#{s}'" }.join(', ')})",
                         name: "corpus_versions_status_values"
      t.check_constraint <<~SQL.squish, name: "corpus_versions_sealed_is_complete"
        status <> 'sealed' OR (sealed_at IS NOT NULL AND content IS NOT NULL
          AND embedding_provider IS NOT NULL AND embedding_model IS NOT NULL AND embedding_dimensions IS NOT NULL)
      SQL
      t.check_constraint "embedding_dimensions IS NULL OR embedding_dimensions > 0",
                         name: "corpus_versions_embedding_dimensions_positive"
      t.check_constraint "status <> 'failed' OR error_message IS NOT NULL", name: "corpus_versions_failed_has_error"
    end
  end
end
