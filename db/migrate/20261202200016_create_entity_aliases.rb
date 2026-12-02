# `entity_aliases` (F6) : formes normalisées sous lesquelles une entité est connue.
# Unicité sur (graph_version_id, entity_id, normalized_alias) : le MÊME alias peut donc désigner
# PLUSIEURS entités d'un graphe (alias ambigu, is_ambiguous = true), mais une entité ne porte pas
# deux fois le même alias. Recherche exacte par l'index (graph_version_id, normalized_alias).
class CreateEntityAliases < ActiveRecord::Migration[8.1]
  def change
    create_table :entity_aliases do |t|
      t.bigint :graph_version_id, null: false
      t.bigint :entity_id, null: false
      t.string :normalized_alias, null: false # forme produite par Roman::TextNormalizer
      t.string :display_alias                 # forme rencontrée, ex. « Mr. Fogg »
      t.integer :mention_count, null: false, default: 0
      t.boolean :is_ambiguous, null: false, default: false
      t.string :origin, null: false, default: "extracted"
      t.timestamps

      t.index [:graph_version_id, :entity_id, :normalized_alias], unique: true,
              name: "index_entity_aliases_uniqueness"
      t.index [:graph_version_id, :normalized_alias], name: "index_entity_aliases_lookup"

      t.check_constraint "normalized_alias ~ '^[a-z0-9]+( [a-z0-9]+)*$'", name: "entity_aliases_normalized_format"
      t.check_constraint "mention_count >= 0", name: "entity_aliases_mention_count"
      t.check_constraint "origin IN ('extracted', 'name')", name: "entity_aliases_origin_values"
    end

    add_foreign_key :entity_aliases, :entities,
                    column: [:graph_version_id, :entity_id], primary_key: [:graph_version_id, :id],
                    on_delete: :cascade, name: "fk_entity_aliases_entity"
  end
end
