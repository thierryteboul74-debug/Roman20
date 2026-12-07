# Distinction entre parties d'un livre (kind = 'part', séparateurs structurels porteurs d'un résumé agrégé)
# et chapitres/sections narratifs (kind = 'chapter'), avec lien hiérarchique parent_id.
class AddKindAndParentToChapters < ActiveRecord::Migration[8.1]
  def change
    add_column :chapters, :kind, :string, null: false, default: "chapter"
    add_reference :chapters, :parent, null: true, foreign_key: { to_table: :chapters, on_delete: :nullify }
    add_check_constraint :chapters, "kind IN ('chapter', 'part')", name: "chapters_kind_values"
  end
end
