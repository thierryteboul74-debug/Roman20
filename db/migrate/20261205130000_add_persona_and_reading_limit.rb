# Chat (validé par le porteur du projet le 2026-12-05) :
#  - messages.persona : qui a répondu (auteur, narrateur ou personnage du livre, et marque-page appliqué),
#    affiché au-dessus de chaque réponse ;
#  - users_books.reading_limit_chapter : marque-page du lecteur pour ce livre (position du dernier chapitre lu ;
#    NULL = aucun marque-page). Partagé par le Chat (anti-spoiler) et l'Explorer.
class AddPersonaAndReadingLimit < ActiveRecord::Migration[8.1]
  def change
    add_column :messages, :persona, :jsonb, null: false, default: {}
    add_column :users_books, :reading_limit_chapter, :integer
    add_check_constraint :users_books, "reading_limit_chapter IS NULL OR reading_limit_chapter >= 0",
                         name: "users_books_reading_limit_positive"
  end
end
