# `entity_mentions` : chaque apparition d'une entité dans un micro-chunk.
# La FK vers chunk_extractions (graph_version_id, chunk_extraction_id, chunk_id) garantit en une
# contrainte : même graphe, micro-chunk de ce corpus, provenance (extraction -> appel LLM -> run).
class CreateEntityMentions < ActiveRecord::Migration[8.1]
  def change
    create_table :entity_mentions do |t|
      t.bigint :graph_version_id, null: false
      t.bigint :entity_id, null: false
      t.bigint :chunk_extraction_id, null: false
      t.bigint :chunk_id, null: false
      t.string :surface_text, null: false   # texte exact (ex. « Mr. Fogg »)
      t.integer :start_char, null: false    # positions DANS le chunk
      t.integer :end_char, null: false
      t.timestamps

      t.index [:entity_id, :chunk_id, :start_char, :end_char], unique: true, name: "index_entity_mentions_uniqueness"
      t.index :chunk_id
      t.index :chunk_extraction_id

      t.check_constraint "start_char >= 0 AND end_char > start_char AND end_char - start_char = char_length(surface_text)",
                         name: "entity_mentions_offsets"
    end

    add_foreign_key :entity_mentions, :entities,
                    column: [:graph_version_id, :entity_id], primary_key: [:graph_version_id, :id],
                    on_delete: :cascade, name: "fk_entity_mentions_entity"
    add_foreign_key :entity_mentions, :chunk_extractions,
                    column: [:graph_version_id, :chunk_extraction_id, :chunk_id],
                    primary_key: [:graph_version_id, :id, :chunk_id],
                    on_delete: :cascade, name: "fk_entity_mentions_extraction"
  end
end
