# Roman 2.0 : exécute le pipeline complet pour un PDF importé (aucune intervention manuelle).
# Relançable : le pipeline reprend là où il s'était arrêté.
module Roman
  class ProcessBookJob < ApplicationJob
    queue_as :default

    def perform(book_id, blob_id)
      blob = ActiveStorage::Blob.find(blob_id)
      blob.open do |file|
        Roman::Pipeline.process!(book: Book.find(book_id), pdf_path: file.path,
                                 log: ->(message) { Rails.logger.info("[Roman::Pipeline] #{message}") })
      end
    end
  end
end
