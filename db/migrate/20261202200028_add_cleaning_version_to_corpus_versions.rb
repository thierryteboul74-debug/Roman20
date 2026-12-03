# Étape 5 : version du NETTOYAGE du texte (lib/roman_pipeline/text_cleaner.rb) enregistrée avec le corpus,
# comme extractor_version et chunker_version. Un corpus nettoyé par une version antérieure (NULL = avant
# conservative-page-cleaning/4, filigranes non retirés) peut ainsi être repéré et retraité (nouvelle version).
# Les corpus existants ne sont pas modifiés (scellés, immuables) : leur valeur reste NULL.
class AddCleaningVersionToCorpusVersions < ActiveRecord::Migration[8.1]
  def change
    add_column :corpus_versions, :cleaning_version, :string
  end
end
