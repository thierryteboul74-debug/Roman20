require "test_helper"

# Genres d'un livre déduits de son synopsis (Roman::Catalog::GenreClassifier) : liste fermée, idempotence,
# genres de l'admin préservés.
class Roman::Catalog::GenreClassifierTest < ActiveSupport::TestCase
  # Passerelle IA simulée : renvoie les genres demandés et compte les appels.
  class FakeGateway
    attr_reader :calls

    def initialize(genres) = (@genres = genres) && (@calls = 0)

    def complete_json_for_pipeline(**)
      @calls += 1
      [{ "genres" => @genres }, nil]
    end
  end

  setup do
    @book = roman_book!
    corpus = Roman::Ingestion::Importer.call(book: @book, pdf_path: tiny_pdf_path)
    Roman::Ingestion::Embedder.call(corpus)
    corpus.seal!
    Roman::Summaries::Summarizer.call(corpus)
  end

  test "attribue au plus 3 genres de la liste fermée et note leur provenance" do
    gateway = FakeGateway.new(["Aventure", "Inventé", "Aventure", "Historique", "Humour", "Romance"])
    names = Roman::Catalog::GenreClassifier.call(@book, gateway: gateway)

    assert_equal %w[Aventure Historique Humour], names
    assert_equal %w[Aventure Historique Humour], @book.reload.genres.order(:name).pluck(:name)
    assert_equal Roman::Catalog::GenreClassifier::SOURCE, @book.metadata.dig("provenance", "genres")
    assert_not Genre.exists?(name: "Inventé")
  end

  test "règles de cohérence : Essai exclut la fiction, Jeunesse exclusif, Historique écarté d'un monde imaginaire ou futur" do
    consistent = Roman::Catalog::GenreClassifier.method(:consistent)
    assert_equal ["Essai"], consistent.call(%w[Essai Historique])
    assert_equal ["Aventure"], consistent.call(%w[Aventure Essai])
    assert_equal ["Science-fiction"], consistent.call(%w[Science-fiction Historique])
    assert_equal %w[Fantasy Aventure], consistent.call(%w[Fantasy Historique Aventure])
    assert_equal %w[Aventure Historique], consistent.call(%w[Aventure Historique])
    assert_equal ["Jeunesse"], consistent.call(%w[Jeunesse Aventure])
    assert_equal ["Jeunesse"], consistent.call(%w[Aventure Jeunesse Humour])
  end

  test "un livre qui a déjà des genres n'est pas reclassé, sauf force" do
    @book.genres = [Genre.find_or_create_by!(name: "Jeunesse")]
    gateway = FakeGateway.new(["Aventure"])

    assert_nil Roman::Catalog::GenreClassifier.call(@book, gateway: gateway)
    assert_equal 0, gateway.calls
    assert_equal ["Aventure"], Roman::Catalog::GenreClassifier.call(@book, gateway: gateway, force: true)
  end

  test "des genres saisis par l'admin ne sont jamais remplacés, même avec force" do
    @book.update!(metadata: @book.metadata.to_h.merge("provenance" => { "genres" => "admin:1" }))
    gateway = FakeGateway.new(["Aventure"])

    assert_nil Roman::Catalog::GenreClassifier.call(@book, gateway: gateway, force: true)
    assert_equal 0, gateway.calls
    assert_empty @book.reload.genres
  end

  test "sans synopsis : rien n'est fait" do
    book = Book.create!(title: "Sans corpus", author: @book.author)
    gateway = FakeGateway.new(["Aventure"])

    assert_nil Roman::Catalog::GenreClassifier.call(book, gateway: gateway)
    assert_equal 0, gateway.calls
  end

  test "après le pipeline, un échec de classification ne bloque pas la fiche" do
    original = Roman::Catalog::GenreClassifier.method(:call)
    Roman::Catalog::GenreClassifier.define_singleton_method(:call) { |*| raise "IA indisponible" }
    assert_nil Roman::Catalog::BookSheet.classify_genres(@book)
  ensure
    Roman::Catalog::GenreClassifier.define_singleton_method(:call, original)
  end
end
