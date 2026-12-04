# Roman 2.0 : exécute le pipeline complet pour un PDF importé (aucune intervention manuelle).
# Relançable : le pipeline reprend là où il s'était arrêté, sans repayer ce qui est déjà fait.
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
    ensure
      # Le PDF déposé a été copié dans la version de corpus : le fichier temporaire de l'écran d'import est supprimé.
      blob.purge_later if blob && !blob.attachments.exists?
    end
  end
end
