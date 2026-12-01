class CreateArtefacts < ActiveRecord::Migration[8.1]
  def change
    create_table :artefacts do |t|
      t.references :chat, null: false, foreign_key: true

      t.timestamps
    end
  end
end
