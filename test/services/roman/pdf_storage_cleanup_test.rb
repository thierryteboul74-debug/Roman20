require "test_helper"

# rake roman:purge_pdfs : PDF encore stockés (anciennes versions) et fichiers temporaires abandonnés.
class Roman::PdfStorageCleanupTest < ActiveSupport::TestCase
  def pdf_blob = ActiveStorage::Blob.create_and_upload!(io: File.open(tiny_pdf_path), filename: "tour.pdf",
                                                        content_type: "application/pdf")

  test "bilan sans rien supprimer, puis suppression sans modifier la version de corpus scellée" do
    corpus = sealed_corpus!(roman_book!, sha: "f" * 64)
    attached = pdf_blob
    # Ancienne version de l'application : PDF attaché à la version de corpus
    ActiveStorage::Attachment.insert!({ name: "pdf", record_type: "CorpusVersion", record_id: corpus.id,
                                        blob_id: attached.id, created_at: Time.current })
    abandoned = pdf_blob.tap { |blob| blob.update_columns(created_at: 2.days.ago) }
    recent = pdf_blob # import en cours : jamais supprimé
    updated_at = corpus.reload.updated_at

    dry = Roman::PdfStorageCleanup.call
    assert_equal [1, 1, false], [dry.attached, dry.temporary, dry.deleted]
    assert ActiveStorage::Blob.exists?(attached.id)

    Roman::PdfStorageCleanup.call(confirm: true)
    refute ActiveStorage::Blob.exists?(attached.id)
    refute ActiveStorage::Blob.exists?(abandoned.id)
    assert ActiveStorage::Blob.exists?(recent.id)
    assert_empty ActiveStorage::Attachment.where(record: corpus)
    assert_equal [updated_at, "sealed"], corpus.reload.values_at(:updated_at, :status)
  end
end
