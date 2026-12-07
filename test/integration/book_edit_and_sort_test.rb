require "test_helper"

# Édition admin de la fiche d'un livre et tris par titre / auteur (ascendant, descendant).
class BookEditAndSortTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  FakeFinder = Struct.new(:result) do
    def lookup(**) = result
  end

  setup do
    @admin = User.create!(email: "admin-edit-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    @reader = User.create!(email: "reader-edit-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: false)
    @book = roman_book!(title: "The two towers")
  end

  test "un lecteur non admin ne voit pas le bouton et ne peut ni éditer ni modifier un livre" do
    sign_in @reader
    get book_path(@book)
    assert_response :success
    assert_select "a[href=?]", edit_book_path(@book), count: 0

    get edit_book_path(@book)
    assert_redirected_to root_path
    patch book_path(@book), params: { book: { title: "Piraté" } }
    assert_redirected_to root_path
    assert_equal "The two towers", @book.reload.title
  end

  test "admin : modifie titre, auteur, année, pages, distinctions, résumé et genres sans écrasement par Enricher" do
    existing_genre = Genre.create!(name: "Fantasy")
    sign_in @admin
    get book_path(@book)
    assert_response :success
    assert_select "a[href=?]", edit_book_path(@book)

    get edit_book_path(@book)
    assert_response :success

    patch book_path(@book), params: {
      book: {
        title: "Les Deux Tours",
        author_name: "J.R.R. Tolkien",
        publication_year: 1954,
        page_number: 416,
        awards: "Prix imaginaire",
        description: "Deuxième tome du Seigneur des Anneaux.",
        genre_ids: [existing_genre.id],
        new_genres: "Épique, Classique"
      }
    }
    assert_redirected_to book_path(@book)
    @book.reload

    assert_equal "Les Deux Tours", @book.title
    assert_equal "J.R.R. Tolkien", @book.author.full_name
    assert_equal 1954, @book.publication_year
    assert_equal 416, @book.page_number
    assert_equal "Prix imaginaire", @book.awards
    assert_equal "Deuxième tome du Seigneur des Anneaux.", @book.description
    assert_equal %w[Classique Fantasy Épique].sort, @book.genres.pluck(:name).sort
    assert_equal "admin:#{@admin.id}", @book.metadata.dig("provenance", "title")
    assert_equal "admin:#{@admin.id}", @book.metadata.dig("provenance", "author")

    # Même si Enricher repasse ensuite, les champs modifiés par l'admin restent prioritaires
    found = {
      "identity" => { "title" => "Wrong Title", "author" => "Wrong Author", "confidence" => "haute" },
      "edition" => { "key" => "/books/OL99M", "publication_year" => 2001 },
      "cover" => { "source" => "open_library", "url" => "https://covers.openlibrary.org/b/id/1-L.jpg", "width" => 400, "height" => 600 }
    }
    Roman::Catalog::Enricher.call(@book, finder: FakeFinder.new(found), force: true)
    @book.reload
    assert_equal "Les Deux Tours", @book.title
    assert_equal "J.R.R. Tolkien", @book.author.full_name
    assert_equal 1954, @book.publication_year
  end

  test "admin : validation si titre vide" do
    sign_in @admin
    patch book_path(@book), params: { book: { title: "" } }
    assert_response :unprocessable_entity
    assert_equal "The two towers", @book.reload.title
  end

  test "tris par titre et par auteur (ascendant et descendant) sur le catalogue et la bibliothèque" do
    Book.delete_all
    a = Book.create!(title: "Zèbre", author: Author.find_or_create_by_full_name!("Alice Martin"))
    b = Book.create!(title: "Alpha", author: Author.find_or_create_by_full_name!("Zoé Bernard"))
    c = Book.create!(title: "Milieu", author: Author.find_or_create_by_full_name!(nil))
    [a, b, c].each { |book| UsersBook.create!(user: @reader, book: book) }

    sign_in @reader

    get catalogue_books_path(sort: "title_asc")
    assert_response :success
    assert_equal %w[Alpha Milieu Zèbre], css_select(".book-card__title").map { |el| el.text.strip }

    get catalogue_books_path(sort: "title_desc")
    assert_response :success
    assert_equal %w[Zèbre Milieu Alpha], css_select(".book-card__title").map { |el| el.text.strip }

    get catalogue_books_path(sort: "author_asc")
    assert_response :success
    assert_equal %w[Zèbre Alpha Milieu], css_select(".book-card__title").map { |el| el.text.strip }

    get books_path(sort: "author_desc")
    assert_response :success
    assert_equal %w[Alpha Zèbre Milieu], css_select(".collection .book-card__title").map { |el| el.text.strip }
    assert_select "select#collection_sort option[selected][value='author_desc']"
  end
end
