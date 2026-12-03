class AddSuggestionsToChatsAndMessages < ActiveRecord::Migration[8.1]
  def change
    # Thème choisi par l'utilisateur (histoire, univers, auteur, personnage, alternative)
    add_column :chats, :theme, :string
    # Mode libre : false = aucune suggestion affichée dans cette conversation
    add_column :chats, :suggestions_enabled, :boolean, default: true, null: false
    # Les questions proposées après une réponse de l'assistant
    add_column :messages, :suggestions, :jsonb, default: [], null: false
  end
end
