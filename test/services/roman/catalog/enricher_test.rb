require "test_helper"

# Fiche d'un livre importé : enrichissement (Open Library simulé) et pipeline en parallèle, puis « prêt ».
class Roman::Catalog::EnricherTest < ActiveSupport::TestCase
  FakeFinder = Struct.new(:result, :calls) do
    def lookup(**args)
      self.calls = Array(calls) + [args]
      result
    end
  end

  FOUND = {
    "identity" => { "source" => "open_library", "work_key" => "/works/OL1100007W", "title" => "Le tour du monde en quatre-vingts jours",
                    "author" => "Jules Verne", "confidence" => "haute" },
    "edition" => { "source" => "open_library", "key" => "/books/OL27071006M", "publication_year" => 2007 },
    "cover" => { "source" => "open_library", "url" => "https://covers.openlibrary.org/b/id/8687844-L.jpg",
                 "width" => 353, "height" => 500, "quality" => "moyenne" }
  }.freeze

  setup do
    @user = User.create!(email: "importateur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @book = Book.create!(title: "Le tour du monde en 80 jours", author: Author.find_or_create_by_full_name!(nil), page_number: 295,
                         metadata: { "import" => { "state" => "processing", "by_user_id" => @user.id, "enrichment" => "pending",
                                                   "candidates" => [{ "title" => "Le tour du monde en 80 jours", "source" => "pdf_metadata", "score" => 3 }],
                                                   "author_hint" => "Jules Verne", "language" => "fre", "title_page_text" => "Jules Verne" },
                                     "provenance" => { "title" => "pdf_metadata", "page_number" => "pdf" } })
    @user.books << @book
  end

  test "fiche complétée : titre, auteur, couverture et année de la même édition, avec leur provenance" do
    finder = FakeFinder.new(FOUND)
    Roman::Catalog::Enricher.call(@book, finder: finder)
    @book.reload

    assert_equal "Le tour du monde en quatre-vingts jours", @book.title
    assert_equal "Jules Verne", @book.author.full_name
    assert_equal "https://covers.openlibrary.org/b/id/8687844-L.jpg", @book.image
    assert_equal 2007, @book.publication_year
    assert_equal 295, @book.page_number # nombre de pages du PDF
    assert_nil @book.awards

    meta = @book.metadata
    assert_equal "done", meta.dig("import", "enrichment")
    assert_nil meta.dig("import", "title_page_text")
    assert_equal "open_library:/books/OL27071006M", meta.dig("provenance", "image")
    assert_equal "open_library:/books/OL27071006M", meta.dig("provenance", "publication_year")
    assert_equal "pdf", meta.dig("provenance", "page_number")
    assert_equal [353, 500], meta["cover"].values_at("width", "height")
    assert_equal "haute", meta["confidence"]
    assert_equal "Jules Verne", finder.calls.first[:author_hint]

    # Pipeline pas encore terminé : toujours en cours de traitement ; idempotent
    assert @book.importing?
    Roman::Catalog::Enricher.call(@book, finder: finder)
    assert_equal 1, finder.calls.size
  end

  test "rien de trouvé : la fiche garde ce que le PDF a donné, sans rien inventer" do
    Roman::Catalog::Enricher.call(@book, finder: FakeFinder.new({ "identity" => nil, "edition" => nil, "cover" => nil }))
    @book.reload
    assert_equal "Le tour du monde en 80 jours", @book.title
    assert_nil @book.image
    assert_nil @book.publication_year
    assert_equal "faible", @book.metadata["confidence"]
    assert_equal "done", @book.metadata.dig("import", "enrichment")
  end

  test "prêt seulement quand la fiche est complète ET le pipeline terminé ; description sans le dénouement" do
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    Roman::Catalog::BookSheet.after_pipeline!(@book)
    @book.reload
    assert_equal "Synopsis : Phileas Fogg et Passepartout voyagent de Londres à Suez.", @book.description
    assert_equal "roman20:synopsis", @book.metadata.dig("provenance", "description")
    assert @book.importing?, "enrichissement pas encore passé"

    Roman::Catalog::Enricher.call(@book, finder: FakeFinder.new(FOUND))
    @book.reload
    refute @book.importing?
    assert_equal "ready", @book.metadata.dig("import", "state")
  end

  test "sources injoignables : enrichissement marqué en échec, la fiche reste celle du PDF" do
    Roman::Catalog::Enricher.mark_failed!(@book, "Net::OpenTimeout")
    assert_equal "failed", @book.reload.metadata.dig("import", "enrichment")
    assert_equal "faible", @book.metadata["confidence"]
  end

  test "un livre en cours d'import n'est visible que de son importateur" do
    other = User.create!(email: "autre-#{SecureRandom.hex(3)}@example.com", password: "password123")
    assert_includes Book.visible_to(@user), @book
    refute_includes Book.visible_to(other), @book

    @book.update!(metadata: @book.metadata.deep_merge("import" => { "state" => "ready" }))
    assert_includes Book.visible_to(other), @book
    seeded = roman_book! # livre sans import automatique : toujours visible
    assert_includes Book.visible_to(other), seeded
  end
end
