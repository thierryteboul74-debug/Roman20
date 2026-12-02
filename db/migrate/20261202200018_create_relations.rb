# `relations` : faits consolidés du graphe (« Fogg -> se_rend_a -> Suez »).
# Score de confiance composite (décision 5), indicateur heuristique sur 100 :
#   confidence_score = 0,40 E + 0,25 P + 0,20 C + 0,15 X  (colonne GÉNÉRÉE par PostgreSQL)
# assertion_type conserve séparément le caractère explicite / inféré / interprété.
class CreateRelations < ActiveRecord::Migration[8.1]
  SCORE_FORMULA = "0.40 * score_evidence_nature + 0.25 * score_evidence_quality " \
                  "+ 0.20 * score_corroboration + 0.15 * score_extraction"

  def change
    create_table :relations do |t|
      t.bigint :graph_version_id, null: false
      t.bigint :subject_entity_id, null: false
      t.references :predicate, null: false, foreign_key: { on_delete: :restrict }
      t.bigint :object_entity_id, null: false
      t.string :assertion_type, null: false
      t.integer :score_evidence_nature, limit: 2, null: false   # E
      t.integer :score_evidence_quality, limit: 2, null: false  # P
      t.integer :score_corroboration, limit: 2, null: false     # C
      t.integer :score_extraction, limit: 2, null: false        # X
      t.virtual :confidence_score, type: :decimal, precision: 5, scale: 2, as: SCORE_FORMULA, stored: true
      t.string :scoring_version, null: false, default: "v1"
      t.timestamps

      t.index [:graph_version_id, :subject_entity_id, :predicate_id, :object_entity_id], unique: true,
              name: "index_relations_uniqueness"
      t.index [:graph_version_id, :id], unique: true
      t.index [:graph_version_id, :object_entity_id]
      t.index [:graph_version_id, :confidence_score]

      t.check_constraint "subject_entity_id <> object_entity_id", name: "relations_distinct_entities"
      t.check_constraint "assertion_type IN ('explicit', 'inferred', 'interpreted')", name: "relations_assertion_type_values"
      t.check_constraint <<~SQL.squish, name: "relations_score_components_range"
        score_evidence_nature BETWEEN 0 AND 100 AND score_evidence_quality BETWEEN 0 AND 100
        AND score_corroboration BETWEEN 0 AND 100 AND score_extraction BETWEEN 0 AND 100
      SQL
    end

    add_foreign_key :relations, :entities,
                    column: [:graph_version_id, :subject_entity_id], primary_key: [:graph_version_id, :id],
                    on_delete: :cascade, name: "fk_relations_subject"
    add_foreign_key :relations, :entities,
                    column: [:graph_version_id, :object_entity_id], primary_key: [:graph_version_id, :id],
                    on_delete: :cascade, name: "fk_relations_object"
  end
end
