require "test_helper"

# Checklist de lancement du Wagon : titres, meta tags, pages 404 et 500, image de partage.
class LaunchChecklistTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "lancement-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @graph, = finalized_graph!
    @graph.activate!
    @book = @graph.book
    @user.users_books.create!(book: @book)
    @chat = Chat.create!(book: @book, user: @user, title: "Le pari")
  end

  def page_title = css_select("title").first.text

  test "favicon : le fichier existe et la page le déclare" do
    assert File.exist?(Rails.public_path.join("icon.png"))
    get new_user_session_path
    assert_select "link[rel='icon'][href='/icon.png']"
  end

  test "pages publiques : connexion et création de compte" do
    get new_user_session_path
    assert_equal "Roman 2.0 | Se connecter", page_title
    get new_user_registration_path
    assert_equal "Roman 2.0 | Créer un compte", page_title
  end
  test "parcours principal : un titre par page, préfixé par Roman 2.0" do
    sign_in @user
    {
      books_path => "Ma bibliothèque",
      catalogue_books_path => "Catalogue des livres",
      new_book_path => "Importer un livre en PDF",
      universe_book_path(@book) => @book.title,
      book_chats_path(@book) => "#{@book.title} : mes conversations",
      new_book_chat_path(@book) => "#{@book.title} : changer l'histoire",
      book_chat_path(@book, @chat) => "#{@book.title} : discussion"
    }.each do |path, title|
      get path
      assert_response :success
      assert_equal "Roman 2.0 | #{title}", page_title, path
    end
  end
  test "page sans titre propre : titre général de plus de 20 caractères" do
    sign_in @user
    get edit_user_registration_path
    assert_equal "Roman 2.0 | Explore l'univers de tes livres", page_title
    assert_operator page_title.length, :>, 20
  end

  test "page publique : description, Open Graph et carte Twitter" do
    get new_user_session_path
    assert_select "meta[name='description'][content]"
    assert_select "meta[property='og:title'][content]"
    assert_select "meta[property='og:description'][content]"
    assert_select "meta[property='og:type'][content='website']"
    assert_select "meta[property='og:url'][content]"
    assert_select "meta[name='twitter:card'][content='summary_large_image']"
  end
  test "les pages 404 et 500 sont personnalisées, avec un titre de plus de 20 caractères" do
    %w[404 500].each do |code|
      html = File.read(Rails.public_path.join("#{code}.html"))
      title = html[%r{<title>(.*?)</title>}m, 1]
      assert_operator title.length, :>, 20
      assert_includes html, "Retourner à la bibliothèque"
      assert_includes html, %(lang="fr")
      assert_includes html, "/roman-logo.svg"
    end
    assert File.exist?(Rails.public_path.join("roman-logo.svg"))
  end
  test "image de partage : 1200 x 630 pixels, déclarée dans la page" do
    # Un PNG commence par 8 octets de signature, puis la largeur et la hauteur (4 octets chacune) à partir de l'octet 16
    width, height = File.binread(Rails.public_path.join("og-image.png"), 24)[16, 8].unpack("NN")
    assert_equal [1200, 630], [width, height]
    get new_user_session_path
    assert_select "meta[property='og:image'][content$='/og-image.png']"
    assert_select "meta[name='twitter:image'][content$='/og-image.png']"
  end
end
