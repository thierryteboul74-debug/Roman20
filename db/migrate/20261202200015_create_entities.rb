# `entities` : personnages, lieux, organisations, objets d'UNE version de graphe.
# Dédoublonnage par (graph_version_id, entity_type, normalized_name). Les alias sont dans
# entity_aliases (F6). Pas de book_id (F4) : le livre se déduit par graph_versions.
class CreateEntities < ActiveRecord::Migration[8.1]
  def change
    create_table :entities do |t|
      t.references :graph_version, null: false, index: false, foreign_key: true # sans cascade (P3)
      t.string :name, null: false
      t.string :normalized_name, null: false
      t.string :entity_type, null: false
      t.text :description
      t.timestamps

      t.index [:graph_version_id, :entity_type, :normalized_name], unique: true,
              name: "index_entities_on_graph_type_normalized_name"
      t.index [:graph_version_id, :id], unique: true

      t.check_constraint "btrim(name) <> ''", name: "entities_name_present"
      t.check_constraint "normalized_name ~ '^[a-z0-9]+( [a-z0-9]+)*$'", name: "entities_normalized_name_format"
      t.check_constraint "entity_type IN ('character', 'location', 'organization', 'object', 'other')",
                         name: "entities_type_values"
    end
  end
end
