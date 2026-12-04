# Fiche livre : provenance des champs, couverture (source, dimensions, qualité), confiance globale,
# identifiants bibliographiques et état de l'import automatique (validé par le porteur du projet).
class AddMetadataToBooks < ActiveRecord::Migration[8.1]
  def change
    add_column :books, :metadata, :jsonb, null: false, default: {}
  end
end
