# Demandes de suppression d'un livre du Catalogue, faites par un lecteur et traitées par un administrateur
# (page Maintenance). Le livre peut disparaître (suppression définitive) : la demande garde donc le titre et
# l'auteur copiés au moment de la demande, et book_id repasse à NULL.
#
#  - une seule demande « pending » par livre (index unique partiel) ;
#  - motif choisi dans une liste fermée (pas de texte libre) ;
#  - statut : pending (en attente), deleted (livre supprimé), refused (demande refusée).
#
class CreateDeletionRequests < ActiveRecord::Migration[8.1]
  REASONS = %w[non_exploitable personal_document other].freeze
  STATUSES = %w[pending deleted refused].freeze

  def change
    create_table :deletion_requests do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.references :book, foreign_key: { on_delete: :nullify }
      t.string :book_title, null: false
      t.string :book_author
      t.string :reason, null: false
      t.string :status, null: false, default: "pending"
      t.references :processed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :processed_at

      t.timestamps
      # la base refuse deux demandes « pending » pour le même livre. Une demande refusée ne compte plus, le livre peut être redemandé.
      t.index :book_id, unique: true, where: "status = 'pending'", name: "index_deletion_requests_one_pending_per_book"
      # la base refuse un motif ou un statut qui ne sont pas dans la liste.
      t.check_constraint "reason IN (#{REASONS.map { |r| "'#{r}'" }.join(', ')})", name: "deletion_requests_reason_values"
      t.check_constraint "status IN (#{STATUSES.map { |s| "'#{s}'" }.join(', ')})", name: "deletion_requests_status_values"
    end
  end
end
