require "test_helper"

# Catalogue et Ma bibliothèque : ajout et retrait sans quitter la page (Turbo Stream), annulation,
# compteur de la navbar, bibliothèque limitée aux livres du lecteur.
class LibraryTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "biblio-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in @user
    @book = roman_book!(title: "Le Tour du monde en quatre-vingts jours #{SecureRandom.hex(2)}")
  end

  def turbo_stream_headers = { "Accept" => "text/vnd.turbo-stream.html, text/html" }

  test "bibliothèque vide : explique sa valeur et propose le catalogue" do
    get books_path
    assert_response :success
    assert_select ".library-empty a[href='#{catalogue_books_path}']"
    assert_select ".book-card", count: 0
    assert_select "#library_count", text: "0"
  end

  test "catalogue : carte avec couverture, titre et bouton Ajouter accessible" do
    get catalogue_books_path
    assert_select ".book-card[data-catalogue-search-target=item] .card-title a[href='#{book_path(@book)}']", text: @book.title
    assert_select "##{ActionView::RecordIdentifier.dom_id(@book, :library)} button[aria-label=?]",
                  "Ajouter « #{@book.title} » à ma bibliothèque"
  end

  test "ajouter depuis le catalogue : état mis à jour, compteur, message avec Annuler" do
    assert_difference -> { @user.books.count }, 1 do
      post book_library_entry_path(@book), headers: turbo_stream_headers
    end
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match "Dans ma bibliothèque", response.body
    assert_match %(<turbo-stream action="update" target="library_count"><template>1</template>), response.body
    assert_match "Annuler", response.body

    # Deux clics ne créent pas de doublon
    assert_no_difference -> { UsersBook.count } do
      post book_library_entry_path(@book), headers: turbo_stream_headers
    end

    get books_path
    assert_select ".book-card .card-title", text: @book.title
    get catalogue_books_path
    assert_select "##{ActionView::RecordIdentifier.dom_id(@book, :library)} .library-toggle.is-in"
  end

  test "retirer puis annuler (ré-ajout)" do
    @user.users_books.create!(book: @book)

    assert_difference -> { @user.books.count }, -1 do
      delete book_library_entry_path(@book), headers: turbo_stream_headers
    end
    assert_match "retiré de ta bibliothèque", response.body

    assert_difference -> { @user.books.count }, 1 do
      post book_library_entry_path(@book), headers: turbo_stream_headers
    end
  end

  test "sans Turbo : retour à la page précédente avec un message" do
    post book_library_entry_path(@book), headers: { "HTTP_REFERER" => catalogue_books_path }
    assert_redirected_to catalogue_books_path
    assert_equal "« #{@book.title} » ajouté à ta bibliothèque.", flash[:notice]
  end

  test "la bibliothèque ne montre que les livres du lecteur ; le catalogue les montre tous" do
    other = roman_book!(title: "Le Comte de Monte-Cristo #{SecureRandom.hex(2)}")
    @user.users_books.create!(book: @book)

    get books_path
    assert_select ".library-all .card-title", text: @book.title
    assert_select ".library-all .card-title", text: other.title, count: 0

    get catalogue_books_path
    assert_select ".card-title", text: other.title
  end

  test "un livre en cours d'import ne peut pas être retiré de la bibliothèque de son importateur" do
    @book.update!(metadata: { "import" => { "state" => "processing", "by_user_id" => @user.id } })
    @user.users_books.create!(book: @book)

    assert_no_difference -> { @user.books.count } do
      delete book_library_entry_path(@book), headers: turbo_stream_headers
    end

    get catalogue_books_path
    assert_select "##{ActionView::RecordIdentifier.dom_id(@book, :library)} button", count: 0
    assert_select ".chip", text: "En cours de traitement"
  end

  test "un livre en cours d'import d'un autre lecteur est introuvable" do
    @book.update!(metadata: { "import" => { "state" => "processing" } })
    post book_library_entry_path(@book), headers: turbo_stream_headers
    assert_response :not_found
  end

  test "fiche du livre : bouton d'ajout" do
    get book_path(@book)
    assert_select ".book-hero__library button", text: /Ajouter/
  end

  test "retrait depuis Ma bibliothèque : la page est rafraîchie (carte et carrousel), Annuler aussi" do
    @user.users_books.create!(book: @book)

    get books_path
    assert_select "meta[name='turbo-refresh-method'][content='morph']"
    assert_select ".library-all form[action='#{book_library_entry_path(@book)}'] input[name=context][value=library]"

    delete book_library_entry_path(@book), params: { context: "library" }, headers: turbo_stream_headers
    assert_match %(<turbo-stream action="refresh"></turbo-stream>), response.body # sans request-id : jamais ignoré
    # L'annulation garde le contexte : le livre réapparaîtra dans la bibliothèque
    assert_match %(name="context" value="library"), response.body

    get books_path
    assert_select ".book-card .card-title", text: @book.title, count: 0
    assert_select ".bookshelf__item", count: 0
  end

  test "ajout depuis le catalogue : pas de rafraîchissement de la page" do
    post book_library_entry_path(@book), headers: turbo_stream_headers
    assert_no_match %(action="refresh"), response.body
  end

  test "carrousel : les 15 derniers livres ajoutés, du plus récent au plus ancien" do
    books = Array.new(16) { |i| roman_book!(title: "Livre #{format('%02d', i)} #{SecureRandom.hex(2)}") }
    books.each_with_index { |book, i| @user.users_books.create!(book: book, created_at: (20 - i).days.ago) }

    get books_path
    titles = css_select(".bookshelf__item").map { |item| item["data-title"] }
    assert_equal books.last(15).reverse.map(&:title), titles
    assert_select ".library-all .book-card", count: 16 # la grille montre tous les livres
  end

  test "catalogue : bulle d'import à côté de la recherche ; bibliothèque : plus de bouton d'en-tête" do
    get catalogue_books_path
    assert_select ".collection__search-row .import-bubble a[href='#{new_book_path}']", text: /Importer/
    assert_select ".import-bubble", text: /Vous ne trouvez pas ce que vous cherchez/

    @user.users_books.create!(book: @book)
    get books_path
    # En-tête : seulement l'accès au catalogue (l'ajout se fait depuis les cartes du catalogue)
    assert_select ".page-head a", count: 1
    assert_select ".page-head a[href='#{catalogue_books_path}']", text: /Parcourir le catalogue/
    assert_select ".import-bubble", count: 0
  end
end
