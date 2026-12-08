# Roman 2.0 : import en arrière-plan d'un export déposé sur la page Transferts (administrateur). Aucun appel IA.
# Le livre d'arrivée est retrouvé (même PDF, sinon même titre) ou créé depuis la fiche de l'export
# (Roman::Transfer::Receiver). Le résultat est noté sur le fichier déposé (Roman::Transfer::Upload).
module Roman
  class ImportBookJob < ApplicationJob
    queue_as :default

    def perform(blob_id)
      upload = Transfer::Upload.find_by(id: blob_id)
      return unless upload&.state == "queued" # retiré ou déjà traité entre-temps

      upload.start!
      stats = upload.blob.open do |file|
        Transfer::Receiver.call(path: file.path, log: ->(message) { Rails.logger.info("[Roman::Transfer] #{message}") })
      end
      upload.finish!("imported", message: Transfer::Upload.summary(stats), book_id: stats[:book_id])
    rescue Transfer::UpToDate => e
      upload.finish!("up_to_date", message: e.message)
    rescue Transfer::Error => e
      upload.finish!("failed", message: e.message)
    rescue ActiveStorage::FileNotFoundError
      upload.finish!("failed", message: "fichier introuvable sur le serveur (redémarré entre-temps) : le déposer à nouveau")
    rescue StandardError => e
      upload&.finish!("failed", message: "erreur inattendue (#{e.class.name}) : #{e.message.lines.first}")
      raise
    end
  end
end
