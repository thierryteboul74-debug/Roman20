require "test_helper"

# Couverture chargée par l'utilisateur : validation, stockage sur le service « covers » (Cloudinary en prod),
# purge d'une éventuelle couverture PDF de repli, et priorité face à Enricher.
class Roman::Catalog::CoverUploadTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  JPEG_PATH = Rails.root.join("test/fixtures/files/cover_320x420.jpg").freeze
  FakeFinder = Struct.new(:result) do
    def lookup(**) = result
  end

  setup do
    @user = User.create!(email: "cover-up-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @book = Book.create!(title: "The Two Towers", author: Author.find_or_create_by_full_name!("J.R.R. Tolkien"))
  end

  test "téléversement valide : attaché sur le service covers, image et provenance enregistrées" do
    file = Rack::Test::UploadedFile.new(JPEG_PATH, "image/jpeg")
    Roman::Catalog::CoverUpload.call(book: @book, user: @user, file: file)
    @book.reload

    assert @book.custom_cover.attached?
    assert_equal "covers", @book.custom_cover.blob.service_name
    assert_equal "image/jpeg", @book.custom_cover.content_type
    expected_path = Rails.application.routes.url_helpers.rails_blob_path(@book.custom_cover.blob, only_path: true)
    assert_equal expected_path, @book.image
    assert_equal "user:#{@user.id}", @book.metadata.dig("provenance", "image")
    assert_equal ["user", 320, 420], @book.metadata["cover"].values_at("source", "width", "height")
  end

  test "remplace une couverture PDF de repli et la purge après enregistrement" do
    @book.pdf_cover.attach(io: JPEG_PATH.open, filename: "couverture-pdf.jpg", content_type: "image/jpeg")
    file = Rack::Test::UploadedFile.new(JPEG_PATH, "image/jpeg")

    Roman::Catalog::CoverUpload.call(book: @book, user: @user, file: file)
    perform_enqueued_jobs

    assert @book.reload.custom_cover.attached?
    refute @book.pdf_cover.attached?
  end

  test "Enricher n'écrase pas une couverture choisie par l'utilisateur" do
    file = Rack::Test::UploadedFile.new(JPEG_PATH, "image/jpeg")
    Roman::Catalog::CoverUpload.call(book: @book, user: @user, file: file)
    user_url = @book.reload.image

    found = {
      "identity" => { "title" => "The Two Towers", "author" => "J.R.R. Tolkien", "confidence" => "haute" },
      "edition" => { "key" => "/books/OL2M", "publication_year" => 1954 },
      "cover" => { "source" => "open_library", "url" => "https://covers.openlibrary.org/b/id/999-L.jpg",
                   "width" => 400, "height" => 600 }
    }
    Roman::Catalog::Enricher.call(@book, finder: FakeFinder.new(found), force: true)
    @book.reload

    assert_equal user_url, @book.image
    assert_equal "user:#{@user.id}", @book.metadata.dig("provenance", "image")
    assert_equal 1954, @book.publication_year
  end

  test "rejette un fichier absent, vide, trop petit ou non image" do
    assert_raises(Roman::Catalog::CoverUpload::InvalidCover) do
      Roman::Catalog::CoverUpload.call(book: @book, user: @user, file: nil)
    end
    assert_raises(Roman::Catalog::CoverUpload::InvalidCover) do
      Roman::Catalog::CoverUpload.call(book: @book, user: @user, file: StringIO.new(""))
    end
    assert_raises(Roman::Catalog::CoverUpload::InvalidCover) do
      Roman::Catalog::CoverUpload.call(book: @book, user: @user, file: StringIO.new("not an image"))
    end

    tiny_gif = "GIF89a\x10\x00\x10\x00\x00\x00\x00;".b # 16x16 < MIN_SIDE (50)
    assert_raises(Roman::Catalog::CoverUpload::InvalidCover) do
      Roman::Catalog::CoverUpload.call(book: @book, user: @user, file: StringIO.new(tiny_gif))
    end
  end
end
