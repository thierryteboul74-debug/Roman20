require "test_helper"

# La fiche livre voyage avec l'export : la base d'arrivée n'a pas besoin de connaître le livre.
class Roman::TransferBookSheetTest < ActiveSupport::TestCase
  JPEG = Rails.root.join("test/fixtures/files/cover_320x420.jpg")

  setup do
    @book = roman_book!
    @book.update!(description: "Un pari autour du monde.", publication_year: 1872, page_number: 300,
                  metadata: { "provenance" => { "image" => "user:1" } })
    @book.genres << Genre.find_or_create_by!(name: "Aventure")
    @book.custom_cover.attach(io: File.open(JPEG), filename: "couverture.jpg", content_type: "image/jpeg")
    @book.update!(image: Roman::Transfer::BookSheet.blob_path(@book.custom_cover.blob))
  end

  # Simule une autre base : même fiche, titre absent d'ici.
  def sheet_for_new_book(title = "Livre transféré #{SecureRandom.hex(4)}")
    sheet = JSON.parse(JSON.generate(Roman::Transfer::BookSheet.dump(@book)))
    sheet["attributes"]["title"] = title
    sheet
  end

  test "un livre absent est créé avec sa fiche, son auteur, ses genres et sa couverture affichée" do
    book = Roman::Transfer::BookSheet.find_or_create!(sheet_for_new_book)

    assert_equal ["Un pari autour du monde.", 1872, 300], [book.description, book.publication_year, book.page_number]
    assert_equal @book.metadata, book.metadata
    assert_equal @book.author, book.author, "auteur existant réutilisé"
    assert_equal ["Aventure"], book.genres.pluck(:name)
    assert book.custom_cover.attached?
    assert_equal File.binread(JPEG), book.custom_cover.download
    assert_equal Roman::Transfer::BookSheet.blob_path(book.custom_cover.blob), book.image
    assert_not_equal @book.image, book.image, "URL du nouveau blob, pas celle de la base d'origine"
  end

  test "un livre de même titre est réutilisé tel quel" do
    assert_no_difference -> { Book.count } do
      assert_equal @book, Roman::Transfer::BookSheet.find_or_create!(sheet_for_new_book(@book.title))
    end
  end

  test "le titre est comparé sans tenir compte de la casse, des accents ni de la ponctuation" do
    @book.update!(title: "LE PETIT PRINCE")
    assert_no_difference -> { Book.count } do
      assert_equal @book, Roman::Transfer::BookSheet.find_or_create!(sheet_for_new_book("Le petit prince"))
    end
  end

  test "un livre qui a déjà ce PDF est réutilisé, même sous un autre titre" do
    corpus = sealed_corpus!(@book)
    assert_no_difference -> { Book.count } do
      assert_equal @book, Roman::Transfer::BookSheet.find_or_create!(sheet_for_new_book,
                                                                     source_sha256: corpus.source_sha256)
    end
  end

  test "une URL de blob sans le fichier correspondant n'est pas recopiée" do
    sheet = sheet_for_new_book
    sheet["attachments"] = []
    assert_nil Roman::Transfer::BookSheet.find_or_create!(sheet).image
  end

  test "une couverture externe (Open Library) est recopiée telle quelle" do
    @book.custom_cover.purge
    @book.update!(image: "https://covers.openlibrary.org/b/id/1-L.jpg")
    assert_equal "https://covers.openlibrary.org/b/id/1-L.jpg",
                 Roman::Transfer::BookSheet.find_or_create!(sheet_for_new_book).image
  end

  test "une pièce jointe inconnue est refusée" do
    sheet = sheet_for_new_book
    sheet["attachments"].first["name"] = "destroy"
    assert_no_difference -> { Book.count } do
      assert_raises(Roman::Transfer::Error) { Roman::Transfer::BookSheet.find_or_create!(sheet) }
    end
  end
end
