# Notifications destinées à un lecteur (onglet « Notifications » de la navbar).
# Deux sortes pour l'instant : un livre de sa bibliothèque a été supprimé, ou sa demande de suppression a été
# refusée. Le titre et l'auteur sont copiés dans la ligne : le livre n'existe plus après une suppression.`

class CreateNotifications < ActiveRecord::Migration[8.1]
  KINDS = %w[book_deleted request_refused].freeze
  def change
    create_table :notifications do |t|
      # une notification de suppression doit survivre au livre, donc elle garde juste son titre et son auteur.
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :kind, null: false
      t.string :book_title, null: false
      t.string :book_author
      t.datetime :read_at

      t.timestamps
      # read_at vide = pas encore lue. Quand le lecteur ouvre l'onglet, on y met la date.
      t.index %i[user_id read_at]
      t.check_constraint "kind IN (#{KINDS.map { |k| "'#{k}'" }.join(', ')})", name: "notifications_kind_values"
    end
  end
end
