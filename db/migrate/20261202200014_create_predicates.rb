# `predicates` : vocabulaire FERMÉ des types de relations, commun à tous les livres.
# Chargé par db/seeds (db/seeds/predicates.yml). Un prédicat utilisé ne se supprime pas : on le désactive.
class CreatePredicates < ActiveRecord::Migration[8.1]
  def change
    create_table :predicates do |t|
      t.string :code, null: false            # ex. se_rend_a
      t.string :label, null: false           # ex. « se rend à »
      t.text :description                    # définition transmise au LLM
      t.string :category, null: false        # spatial | social | action | possession | other
      t.boolean :is_symmetric, null: false, default: false # « symmetric » est un mot réservé SQL
      t.boolean :active, null: false, default: true
      t.timestamps

      t.index :code, unique: true

      t.check_constraint "code ~ '^[a-z][a-z0-9_]*$'", name: "predicates_code_format"
      t.check_constraint "category IN ('spatial', 'social', 'action', 'possession', 'other')",
                         name: "predicates_category_values"
    end
  end
end
