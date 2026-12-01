class CreateBooks < ActiveRecord::Migration[8.1]
  def change
    create_table :books do |t|
      t.string :title
      t.text :awards
      t.text :description
      t.string :status
      t.integer :publication_year
      t.integer :page_number
      t.references :author, null: false, foreign_key: true

      t.timestamps
    end
  end
end
