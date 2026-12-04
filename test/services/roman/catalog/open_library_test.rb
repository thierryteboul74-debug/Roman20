require "test_helper"

# Recherche de la fiche dans Open Library (faux accès HTTP : aucun appel réseau).
class Roman::Catalog::OpenLibraryTest < ActiveSupport::TestCase
  SEARCH = "https://openlibrary.org/search.json".freeze
  COVER = "https://covers.openlibrary.org/b/id/".freeze

  CANDIDATES = [{ "title" => "Alice au pays des merveilles", "source" => "pdf_title_page", "score" => 3.9 },
                { "title" => "Alice au pays des Merveilles", "source" => "pdf_metadata", "score" => 3.5 }].freeze

  def edition(key, title, cover: nil, lang: "fre", date: "2012", publisher: "Pocket", pages: 126, isbn: "9782266000000")
    { "key" => "/books/#{key}", "title" => title, "covers" => [cover].compact, "publish_date" => date,
      "languages" => [{ "key" => "/languages/#{lang}" }], "publishers" => [publisher], "number_of_pages" => pages,
      "isbn_13" => [isbn] }
  end

  # Cas réel d'« Alice au pays des merveilles » : la seule édition française illustrée est rattachée à l'œuvre
  # anglaise ; une adaptation homonyme (autre auteur) figure dans les résultats.
  def alice_http
    FakeCatalogHttp.new
      .json(SEARCH, { "docs" => [
        { "key" => "/works/OL138052W", "title" => "Alice's Adventures in Wonderland", "author_name" => ["Lewis Carroll"], "edition_count" => 3549 },
        { "key" => "/works/OL35748805W", "title" => "Alice Au Pays des Merveilles", "author_name" => ["Lewis Carroll"], "edition_count" => 3 },
        { "key" => "/works/OL11348922W", "title" => "Alice au pays des merveilles", "author_name" => ["Walt Disney"], "edition_count" => 1 }
      ] })
      .json("https://openlibrary.org/works/OL35748805W/editions.json", { "entries" => [
        edition("OL1M", "Alice Au Pays des Merveilles", publisher: "Independently Published", date: "2021")
      ] })
      .json("https://openlibrary.org/works/OL138052W/editions.json", { "entries" => [
        edition("OL2M", "Alice's Adventures in Wonderland", cover: 10, lang: "eng"),
        edition("OL3M", "Alice au pays des merveilles", cover: 111, date: "2012-03"),
        edition("OL4M", "Alice au pays des merveilles", cover: 222, date: "2015"),
        edition("OL5M", "Alice au pays des merveilles", cover: 333, date: "2021", publisher: "Independently Published")
      ] })
      .image("#{COVER}111-", width: 351, height: 500)
      .image("#{COVER}222-", width: 100, height: 150)  # miniature
      .image("#{COVER}333-", width: 400, height: 600)
      .image("#{COVER}10-", width: 400, height: 600)
  end

  def lookup(http, **options)
    Roman::Catalog::OpenLibrary.new(http: http).lookup(candidates: CANDIDATES, author_hint: "Lewis Carroll",
                                                       title_page_text: "Lewis Carroll\nALICE AU PAYS\nDES MERVEILLES",
                                                       language: "fre", **options)
  end

  test "Alice : œuvre confirmée par l'auteur du PDF, meilleure couverture française vérifiée" do
    http = alice_http
    result = lookup(http)

    identity = result["identity"]
    assert_equal "Alice au pays des merveilles", identity["title"]
    assert_equal "Lewis Carroll", identity["author"]
    assert_equal "haute", identity["confidence"]
    assert identity["author_confirmed_by_pdf"]

    cover = result["cover"]
    assert_equal "https://covers.openlibrary.org/b/id/111-L.jpg", cover["url"]
    assert_equal [351, 500, "image/jpeg", "moyenne"], cover.values_at("width", "height", "content_type", "quality")

    # Année et pages : de la MÊME édition que la couverture
    assert_equal "/books/OL3M", result["edition"]["key"]
    assert_equal 2012, result["edition"]["publication_year"]

    # La miniature est écartée, l'édition anglaise et l'adaptation Disney ne sont jamais examinées
    assert_includes http.requests, "#{COVER}222-L.jpg"
    refute_includes http.requests, "#{COVER}10-L.jpg"
    refute(http.requests.any? { |url| url.include?("OL11348922W") })
  end

  test "auteur contredit par le PDF : aucune œuvre retenue (rien n'est inventé)" do
    result = Roman::Catalog::OpenLibrary.new(http: alice_http).lookup(
      candidates: CANDIDATES, author_hint: "Pierre Boglioni", title_page_text: "PIETRO BOGLIONI", language: "fre"
    )
    assert_equal({ "identity" => nil, "edition" => nil, "cover" => nil }, result)
  end

  test "aucune couverture satisfaisante : couverture et édition nulles, identité conservée" do
    http = alice_http.image(COVER, width: 90, height: 140)
    result = lookup(http)
    assert_equal "Lewis Carroll", result["identity"]["author"]
    assert_nil result["cover"]
    assert_nil result["edition"]
  end

  test "réponse qui n'est pas une image : couverture écartée" do
    http = alice_http.image("#{COVER}111-", width: 351, height: 500, content_type: "text/html")
    assert_equal "https://covers.openlibrary.org/b/id/333-L.jpg", lookup(http)["cover"]["url"]
  end

  test "traduction rattachée à l'œuvre originale : retenue grâce à l'auteur et au titre des éditions" do
    http = FakeCatalogHttp.new
      .json(SEARCH, { "docs" => [{ "key" => "/works/OL27482W", "title" => "The Hobbit", "author_name" => ["J.R.R. Tolkien"], "edition_count" => 482 }] })
      .json("https://openlibrary.org/works/OL27482W/editions.json", { "entries" => [
        edition("OL9M", "Bilbo le Hobbit", cover: 444, date: "2013", publisher: "Le Livre de Poche")
      ] })
      .image("#{COVER}444-", width: 302, height: 500)
    result = Roman::Catalog::OpenLibrary.new(http: http).lookup(
      candidates: [{ "title" => "Bilbo le Hobbit", "source" => "pdf_title_page", "score" => 4.1 }],
      author_hint: "J.R.R. Tolkien", title_page_text: "Bilbo le Hobbit\nJ.R.R. Tolkien", language: "fre"
    )
    assert_equal ["Bilbo le Hobbit", "J.R.R. Tolkien", "haute"], result["identity"].values_at("title", "author", "confidence")
    assert_equal 2013, result["edition"]["publication_year"]
  end
end
