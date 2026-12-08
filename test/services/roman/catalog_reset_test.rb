require "test_helper"

# Remise à zéro du Catalogue (phase MVP) : tous les livres et ce qui en dépend, sauf ceux à garder ; comptes conservés.
class Roman::CatalogResetTest < ActiveSupport::TestCase
  test "supprime tous les livres sauf ceux à garder, avec leurs traitements ; les comptes restent" do
    kept = roman_book!
    gone = roman_book!
    Roman::Pipeline.process!(book: gone, pdf_path: tiny_pdf_path)
    reader = User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    UsersBook.create!(user: reader, book: gone)

    result = Roman::CatalogReset.call(except: [kept.id])
    assert_includes result.deleted, gone.title
    assert_empty result.skipped
    assert Book.exists?(kept.id)
    assert_not Book.exists?(gone.id)
    assert_equal 0, CorpusVersion.where(book_id: gone.id).count
    assert_equal 0, GraphVersion.where(book_id: gone.id).count
    assert User.exists?(reader.id)
    assert_empty Roman::Integrity.problems
  end

  test "un livre en cours de traitement n'est pas supprimé : il est signalé" do
    busy = roman_book!
    corpus = CorpusVersion.start_ingestion!(book: busy, source_filename: "tour.pdf", source_sha256: SecureRandom.hex(32))
    result = Roman::CatalogReset.call
    assert Book.exists?(busy.id)
    assert_match(/traitement est en cours/, result.skipped.fetch(busy.title))
    assert_equal "importing", corpus.reload.status
  end
end
