# Roman 2.0 : supprime les PDF encore stockés depuis que le PDF source n'est plus conservé (rake roman:purge_pdfs).
#   - PDF attachés aux versions de corpus (anciennes versions de l'application) ;
#   - fichiers temporaires d'import abandonnés (déposés il y a plus d'un jour, jamais traités).
# Les versions de corpus scellées sont immuables (triggers PostgreSQL) : la ligne d'attachement est supprimée
# directement, sans « touch » de la version. Un fichier déjà absent du disque (Heroku) n'empêche rien.
module Roman
  class PdfStorageCleanup
    Result = Struct.new(:attached, :temporary, :bytes, :deleted, keyword_init: true)

    TEMPORARY_AGE = 1.day

    def self.call(confirm: false) = new.call(confirm: confirm)

    def call(confirm: false)
      attachments = ActiveStorage::Attachment.where(record_type: "CorpusVersion", name: "pdf").includes(:blob).to_a
      temporary = ActiveStorage::Blob.unattached.where(content_type: "application/pdf")
                                     .where(created_at: ...TEMPORARY_AGE.ago).to_a
      bytes = attachments.sum { |a| a.blob.byte_size } + temporary.sum(&:byte_size)
      if confirm
        attachments.each do |attachment|
          blob = attachment.blob
          attachment.delete # SQL direct : pas de touch de la version de corpus scellée
          blob.purge
        end
        temporary.each(&:purge)
      end
      Result.new(attached: attachments.size, temporary: temporary.size, bytes: bytes, deleted: confirm)
    end
  end
end
