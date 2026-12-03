# `relation_evidences` : citations exactes qui prouvent une relation, avec leur provenance,
# leur nature (explicite / inférée / interprétée), leur qualité et la confiance d'extraction.
class CreateRelationEvidences < ActiveRecord::Migration[8.1]
  def change
    create_table :relation_evidences do |t|
      t.bigint :graph_version_id, null: false
      t.bigint :relation_id, null: false
      t.bigint :chunk_extraction_id, null: false
      t.bigint :chunk_id, null: false
      t.text :quote, null: false
      t.integer :start_char, null: false   # positions DANS le chunk
      t.integer :end_char, null: false
      t.string :assertion_type, null: false
      t.integer :quality_score, limit: 2, null: false
      t.integer :extraction_confidence, limit: 2, null: false
      t.timestamps

      t.index [:relation_id, :chunk_id, :start_char, :end_char], unique: true, name: "index_relation_evidences_uniqueness"
      t.index :chunk_id
      t.index :chunk_extraction_id

      t.check_constraint "start_char >= 0 AND end_char > start_char AND end_char - start_char = char_length(quote)",
                         name: "relation_evidences_offsets"
      t.check_constraint "assertion_type IN ('explicit', 'inferred', 'interpreted')",
                         name: "relation_evidences_assertion_type_values"
      t.check_constraint "quality_score BETWEEN 0 AND 100 AND extraction_confidence BETWEEN 0 AND 100",
                         name: "relation_evidences_scores_range"
    end

    add_foreign_key :relation_evidences, :relations,
                    column: [:graph_version_id, :relation_id], primary_key: [:graph_version_id, :id],
                    on_delete: :cascade, name: "fk_relation_evidences_relation"
    add_foreign_key :relation_evidences, :chunk_extractions,
                    column: [:graph_version_id, :chunk_extraction_id, :chunk_id],
                    primary_key: [:graph_version_id, :id, :chunk_id],
                    on_delete: :cascade, name: "fk_relation_evidences_extraction"
  end
end
