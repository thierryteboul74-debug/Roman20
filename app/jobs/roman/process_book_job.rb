# Roman 2.0 : exécute le pipeline complet pour un PDF importé (aucune intervention manuelle).
# Le PDF déposé n'est qu'un fichier TEMPORAIRE : il est supprimé à la fin, réussite ou échec. Une fois le texte
# extrait, une reprise se fait sans lui (Roman::ResumeCorpusJob) ; avant, il faut réimporter le PDF.
#   limit    : nombre maximal d'extractions du graphe (essai partiel) ; nil = traitement complet
#   activate : "auto" (activé si le livre n'a pas de graphe actif) ou "always" (remplace le graphe actif)
#   reprocess : true = nouvelle version de corpus si l'existante vient d'un pipeline antérieur
module Roman
  class ProcessBookJob < ApplicationJob
    queue_as :default

    def perform(book_id, blob_id, limit = nil, activate = "auto", reprocess = false)
      blob = ActiveStorage::Blob.find(blob_id)
      book = Book.find(book_id)
      result = blob.open do |file|
        Roman::Pipeline.process!(book: book, pdf_path: file.path, extraction_limit: limit,
                                 activate: activate == "always" ? :always : :auto, reprocess: reprocess,
                                 log: ->(message) { Rails.logger.info("[Roman::Pipeline] #{message}") })
      end
      # Fiche du livre : description tirée du synopsis, puis passage à l'état « prêt » si la fiche est complète.
      Roman::Catalog::BookSheet.after_pipeline!(book) if result.status == :ready
    rescue Roman::Pipeline::NoText
      # Échec attendu (PDF scanné), déjà enregistré sur la version de corpus : la page d'analyse l'explique.
      Rails.logger.info("[Roman::Pipeline] livre ##{book_id} : PDF sans texte exploitable")
    ensure
      # PDF non conservé : seul le résultat des traitements reste en base.
      blob&.purge_later
    end
  end
end
