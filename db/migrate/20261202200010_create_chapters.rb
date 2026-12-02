# `chapters` : chapitres détectés dans une version de corpus (gelés au scellement).
class CreateChapters < ActiveRecord::Migration[8.1]
  def change
    create_table :chapters do |t|
      t.references :corpus_version, null: false, index: false,
                                    foreign_key: { on_delete: :cascade } # cascade seulement si la version est supprimable (importing/failed)
      t.integer :position, null: false
      t.string :title
      t.integer :start_char, null: false # positions dans corpus_versions.content
      t.integer :end_char, null: false
      t.timestamps

      t.index [:corpus_version_id, :position], unique: true
      t.index [:corpus_version_id, :id], unique: true # cible de la FK composite de chunks

      t.check_constraint "position >= 0", name: "chapters_position_positive"
      t.check_constraint "start_char >= 0 AND end_char > start_char", name: "chapters_offsets"
    end
  end
end
