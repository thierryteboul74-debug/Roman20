class AddAlternativeModeToChats < ActiveRecord::Migration[8.1]
  def change
    # "discussion" (chat classique) ou "alternative" (catégorie « Et si… »)
    add_column :chats, :mode, :string, default: "discussion", null: false
    # Type d'altération : "tete", "evenement" ou "personnalite"
    add_column :chats, :alteration_type, :string
    # Le cadre de l'histoire alternative (points de départ, plus tard la lecture choisie…)
    add_column :chats, :setup, :jsonb, default: {}, null: false
  end
end
