require "test_helper"

# Couverture de repli : illustration de la 1re page du PDF, utilisée quand Open Library n'en fournit pas.
class Roman::Catalog::PdfCoverTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  JPEG = Rails.root.join("test/fixtures/files/cover_320x420.jpg").binread.freeze
  NOTHING = { "identity" => nil, "edition" => nil, "cover" => nil }.freeze

  FakeFinder = Struct.new(:result) do
    def lookup(**) = result
  end

  setup do
    @user = User.create!(email: "couverture-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @book = Book.create!(title: "Le petit prince", author: Author.find_or_create_by_full_name!(nil), page_number: 3,
                         metadata: { "import" => { "state" => "processing", "by_user_id" => @user.id, "enrichment" => "pending",
                                                   "candidates" => [{ "title" => "Le petit prince", "source" => "pdf_title_page", "score" => 3 }] },
                                     "provenance" => { "title" => "pdf_title_page", "page_number" => "pdf" } })
  end

  def pdf(images)
    TinyPdf.write(Rails.root.join("tmp/roman_cover_#{SecureRandom.hex(4)}.pdf").to_s,
                  [["Antoine de Saint-Exupéry", "LE PETIT PRINCE"], ["Chapitre I"]], images: images)
  end

  def flate(width, height, color_space: "DeviceRGB")
    n = color_space == "DeviceRGB" ? 3 : 1
    { data: Zlib::Deflate.deflate("\x80".b * (width * height * n)), width: width, height: height,
      filter: "FlateDecode", color_space: color_space }
  end

  def jpeg = { data: JPEG, width: 320, height: 420, filter: "DCTDecode" }

  test "extraction : la plus grande illustration de la 1re page, les logos et vignettes sont écartés" do
    image = Roman::Catalog::PdfCover.extract(pdf([flate(60, 60, color_space: "DeviceGray"), jpeg]))
    assert_equal ["image/jpeg", 320, 420], [image.content_type, image.width, image.height]
    assert_equal JPEG.b, image.bytes

    assert_nil Roman::Catalog::PdfCover.extract(pdf([flate(120, 200)])) # trop petite
    assert_nil Roman::Catalog::PdfCover.extract(pdf([flate(1200, 300)])) # bandeau
    assert_nil Roman::Catalog::PdfCover.extract(pdf([]))
    assert_nil Roman::Catalog::PdfCover.extract(Rails.root.join("Gemfile").to_s) # pas un PDF : pas d'erreur
  end

  test "extraction : image compressée sans JPEG réencodée en PNG valide" do
    image = Roman::Catalog::PdfCover.extract(pdf([flate(300, 360)]))
    info = Roman::Catalog::ImageInfo.read(image.bytes)
    assert_equal ["image/png", "png", 300, 360], [image.content_type, info.format, info.width, info.height]
    Zlib::Inflate.inflate(image.bytes[41..]) # le flux IDAT se décompresse (en-tête 8 + IHDR 25 + longueur et type 8)
  end

  test "Open Library sans couverture : l'illustration du PDF devient la couverture, sans année" do
    Roman::Catalog::PdfCover.attach!(@book, pdf([jpeg]))
    Roman::Catalog::Enricher.call(@book, finder: FakeFinder.new(NOTHING))
    @book.reload

    assert_equal Rails.application.routes.url_helpers.rails_blob_path(@book.pdf_cover.blob, only_path: true), @book.image
    assert_nil @book.publication_year
    assert_equal "pdf:page1", @book.metadata.dig("provenance", "image")
    assert_nil @book.metadata.dig("provenance", "publication_year")
    assert_equal ["pdf", 1, 320, 420, "moyenne"], @book.metadata["cover"].values_at("source", "page", "width", "height", "quality")

    # Relance forcée, toujours rien chez Open Library : la couverture du PDF et sa provenance restent
    Roman::Catalog::Enricher.call(@book, finder: FakeFinder.new(NOTHING), force: true)
    assert_equal "pdf:page1", @book.reload.metadata.dig("provenance", "image")
    perform_enqueued_jobs
    assert @book.reload.pdf_cover.attached?, "couverture affichée : conservée"
  end

  test "Open Library a une couverture valable : elle reste prioritaire sur celle du PDF" do
    Roman::Catalog::PdfCover.attach!(@book, pdf([jpeg]))
    found = NOTHING.merge("edition" => { "key" => "/books/OL1M", "publication_year" => 1946 },
                          "cover" => { "source" => "open_library", "url" => "https://covers.openlibrary.org/b/id/1-L.jpg",
                                       "width" => 400, "height" => 600 })
    Roman::Catalog::Enricher.call(@book, finder: FakeFinder.new(found))
    @book.reload
    assert_equal "https://covers.openlibrary.org/b/id/1-L.jpg", @book.image
    assert_equal 1946, @book.publication_year
    assert_equal "open_library:/books/OL1M", @book.metadata.dig("provenance", "image")
    # Couverture du PDF inutile : elle n'est pas gardée (Cloudinary ne contient que les couvertures affichées)
    perform_enqueued_jobs
    refute @book.reload.pdf_cover.attached?
  end

  test "Open Library injoignable : l'illustration du PDF devient la couverture" do
    Roman::Catalog::PdfCover.attach!(@book, pdf([jpeg]))
    Roman::Catalog::Enricher.mark_failed!(@book, "Net::OpenTimeout")
    @book.reload
    assert @book.image.present?
    assert_equal "pdf:page1", @book.metadata.dig("provenance", "image")
    assert_equal "failed", @book.metadata.dig("import", "enrichment")
  end

  test "import d'un PDF : l'illustration de la 1re page est conservée pour la fiche" do
    file = Rack::Test::UploadedFile.new(pdf([jpeg]), "application/pdf", original_filename: "le_petit_prince.pdf")
    book = Roman::PdfBookImport.call(user: @user, file: file).book
    assert book.pdf_cover.attached?
    assert_equal "image/jpeg", book.pdf_cover.content_type
    assert_equal "covers", book.pdf_cover.blob.service_name, "service dédié aux couvertures (Cloudinary en production)"
    assert_nil book.image # pas encore affichée : Open Library d'abord
  end
end
