require "test_helper"

# Mon univers : la sélection d'un livre dans la bibliothèque ouvre son univers (reprendre, Chat, Explorer,
# What If) ; la fiche du livre reste accessible sur demande. Navigation : le livre actif et ses trois portes.
class UniverseTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "univers-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in @user
    @graph, @data = finalized_graph!
    @graph.activate!
    @book = @graph.book
    @book.update!(description: "Phileas Fogg parie qu'il fera le tour du monde en quatre-vingts jours.")
    @user.users_books.create!(book: @book)
  end

  test "bibliothèque : la carte et le carrousel ouvrent l'univers ; catalogue : la carte ouvre la fiche" do
    get books_path
    assert_select ".library-all .book-card .card-title a[href=?]", universe_book_path(@book)
    assert_select ".bookshelf__item[href=?]", universe_book_path(@book)

    get catalogue_books_path
    assert_select ".book-card .card-title a[href=?]", book_path(@book)
  end

  test "univers sans activité : présentation, fiche sur demande, trois portes au premier plan" do
    get universe_book_path(@book)
    assert_response :success
    assert_select ".universe-hero__title", text: @book.title
    assert_select ".universe-hero__lead", text: /tour du monde/
    assert_select ".universe-hero__cover-link[href=?]", book_path(@book)
    assert_select ".universe-hero__about[href=?]", book_path(@book)
    assert_select ".universe-body--fresh"
    assert_select ".universe-resume h2", text: "Votre exploration commence ici"
    assert_select ".door-list form[action=?]", book_chats_path(@book)            # Chat
    assert_select ".door--explorer[href=?]", book_graph_path(@book), text: /Phileas Fogg|Passepartout/
    assert_select ".door--what-if[href=?]", new_book_chat_path(@book)            # What If (Changer l'histoire)
  end

  test "reprendre : conversation, histoire alternative et séance d'exploration, avec leur contexte" do
    chat = Chat.create!(book: @book, user: @user, title: "Pourquoi Fogg accepte-t-il ce pari ?")
    chat.messages.create!(role: "user", content: "Pourquoi Fogg accepte-t-il ce pari ?")
    chat.messages.create!(role: "assistant", content: "Fogg est un homme **méthodique**, attaché à la précision.")
    alternative = Chat.create!(book: @book, user: @user, title: "Et si Fogg avait manqué le train ?",
                               mode: "alternative", alteration_type: "evenement")
    alternative.messages.create!(role: "user", content: "Et si Fogg avait manqué le train ?")
    alternative.update_columns(updated_at: 2.days.ago)
    [@data[:passepartout], @data[:passepartout], @data[:fogg]].each do |entity|
      ExplorationEvent.create!(user: @user, book: @book, graph_version: @graph, kind: "entity_opened", entity: entity,
                               created_at: 3.days.ago)
    end
    ExplorationEvent.create!(user: @user, book: @book, graph_version: @graph, kind: "relation_opened",
                             relation: @data[:relation], created_at: 3.days.ago)

    get universe_book_path(@book)
    assert_select ".universe-resume h2", text: "Reprendre là où vous en étiez"
    cards = css_select(".activity-card")
    assert_equal 3, cards.size # de la plus récente à la plus ancienne

    assert_select cards[0], ".activity-card__link[href=?]", book_chat_path(@book, chat)
    assert_select cards[0], ".activity-card__kind", text: /Chat/
    assert_select cards[0], ".activity-card__meta", text: /Aujourd'hui.*2 messages/m
    assert_select cards[0], ".activity-card__preview", text: "Fogg est un homme méthodique, attaché à la précision."

    assert_select cards[1], ".activity-card__kind", text: /What If/
    assert_select cards[1], ".activity-card__meta", text: /Un événement.*Il y a 2 jours/m

    assert_select cards[2], ".activity-card__title", text: "Autour de Passepartout"
    assert_select cards[2], ".activity-card__meta", text: /Explorer.*2 entités et 1 lien consultés/m
    assert_select cards[2], ".activity-card__link[href=?]", book_graph_path(@book)
  end

  test "navigation : livre actif, couverture vers la fiche, Chat / Explorer / What If, Bibliothèque seule" do
    get universe_book_path(@book)
    assert_select ".nav-universe__cover-link[href=?]", book_path(@book)
    assert_select ".nav-universe__titles.is-active[href=?]", universe_book_path(@book)
    # Mini-barre : la couverture du lien vers l'univers (la couverture vers la fiche y est masquée)
    assert_select ".nav-universe__titles .nav-universe__mini"
    assert_select ".nav-universe .app-navbar__tab", text: "Chat"
    assert_select ".nav-universe .app-navbar__tab[href=?]", book_graph_path(@book), text: "Explorer"
    assert_select ".nav-universe .app-navbar__tab[href=?]", new_book_chat_path(@book), text: "What If"
    assert_select ".app-navbar__tab", text: "Catalogue", count: 0

    # Le livre actif reste rappelé ailleurs dans l'application (dernier univers ouvert)
    get books_path
    assert_select ".nav-universe__title", text: @book.title
  end

  test "navigation : Chat reprend la dernière conversation ; Explorer absent sans graphe finalisé" do
    chat = Chat.create!(book: @book, user: @user, title: "Le pari")
    chat.messages.create!(role: "user", content: "Le pari ?")
    get book_chat_path(@book, chat)
    assert_select ".nav-universe .app-navbar__tab.is-active[href=?]", book_chat_path(@book, chat), text: "Chat"

    other = roman_book!(title: "Sans graphe #{SecureRandom.hex(2)}")
    get universe_book_path(other)
    assert_select ".nav-universe .app-navbar__tab", text: "Explorer", count: 0
    assert_select ".door--explorer", count: 0
  end

  test "un livre en cours d'import ouvre le suivi de son analyse" do
    @book.update!(metadata: { "import" => { "state" => "processing", "by_user_id" => @user.id } })
    get universe_book_path(@book)
    assert_redirected_to analysis_book_path(@book)
  end

  test "fiche du livre : entrer dans l'univers" do
    get book_path(@book)
    assert_select ".book-hero__actions a.btn-primary[href=?]", universe_book_path(@book), text: /Entrer dans l'univers/
  end

  test "page du chat : historique en sous-menu de « Chat », en-tête réduit au titre et à « Nouvelle conversation »" do
    chat = Chat.create!(book: @book, user: @user, title: "Le pari")
    chat.messages.create!(role: "user", content: "Le pari ?")
    older = Chat.create!(book: @book, user: @user, title: "Passepartout")
    older.messages.create!(role: "user", content: "Qui est Passepartout ?")

    get book_chat_path(@book, chat)
    # Sous-menu de l'entrée Chat de la barre latérale
    assert_select ".nav-universe li:has(> .app-navbar__tab.is-active) .nav-history" do
      assert_select "li#item_chat_#{chat.id}.is-active .nav-history__item-title", text: "Le pari"
      assert_select "li#item_chat_#{older.id} a[href=?]", book_chat_path(@book, older)
      assert_select "li#item_chat_#{older.id} form[action=?] input[name=current_chat_id][value=?]", chat_path(older), chat.id.to_s
    end
    assert_select ".chat-app__sidebar", count: 0
    # En-tête : titre de la conversation, pas de livre ni de « Changer l'histoire »
    assert_select ".chat-app__header h1#chat_title", text: "Le pari"
    # Compagnon de lecture : un seul, rendu par le layout (au-dessus des pages), plus dans l'en-tête
    assert_select "body > #companion.companion[data-turbo-permanent][data-controller=companion] svg[data-state=neutral]", count: 1
    assert_select ".chat-app__header .companion", count: 0
    assert_select ".chat-app[data-what-if=false]"
    assert_select ".chat-app__header .chat-app__cover, .chat-app__header .btn-story", count: 0
    assert_select ".chat-app__header form[action=?] button[aria-label=?]", book_chats_path(@book), "Nouvelle conversation"

    # Ailleurs dans l'univers : pas d'historique ; le compagnon est toujours là
    get universe_book_path(@book)
    assert_select ".nav-history", count: 0
    assert_select "body > #companion[data-turbo-permanent]", count: 1
  end

  test "histoire alternative : historique en sous-menu de « What If »" do
    alternative = Chat.create!(book: @book, user: @user, title: "Et si…", mode: "alternative", alteration_type: "evenement")
    alternative.messages.create!(role: "user", content: "Et si Fogg perdait ?")
    get book_chat_path(@book, alternative)
    assert_select ".app-navbar__tab.is-active", text: "What If"
    assert_select "li:has(> .app-navbar__tab.is-active) .nav-history li#item_chat_#{alternative.id}"
    # Le compagnon reconnaît le What If (surprise à l'arrivée d'une suite)
    assert_select ".chat-app[data-what-if=true]"
  end

  test "compagnon de lecture : absent hors connexion" do
    sign_out @user
    get new_user_session_path
    assert_select "#companion", count: 0
  end

  test "What If : « Dans la tête de… » n'est plus proposé (persona Personnage du chat) ; les anciennes restent lisibles" do
    get new_book_chat_path(@book)
    assert_select "input[name=alteration_type][value=tete]", count: 0
    assert_select "input[name=alteration_type][value=evenement]"

    assert_no_difference -> { Chat.count } do
      post book_chats_path(@book), params: { mode: "alternative", alteration_type: "tete" }
    end
    assert_redirected_to new_book_chat_path(@book)

    old = Chat.create!(book: @book, user: @user, title: "Javert", mode: "alternative", alteration_type: "tete")
    old.messages.create!(role: "user", content: "Entre dans la tête de Fogg")
    get book_chat_path(@book, old)
    assert_response :success
  end

  test "Explorer : la frise reçoit le marque-page enregistré du lecteur" do
    UsersBook.find_by!(user: @user, book: @book).update!(reading_limit_chapter: 1)
    get book_graph_path(@book)
    assert_select ".graph[data-book-strip-saved-value='1'][data-book-strip-bookmark-url-value=?]", book_bookmark_path(@book)
  end

  test "conversation supprimée entre-temps : pas de page d'erreur ; confirmation dans la fenêtre de l'application" do
    kept = Chat.create!(book: @book, user: @user, title: "Le pari")
    kept.messages.create!(role: "user", content: "Le pari ?")
    gone = Chat.create!(book: @book, user: @user, title: "Fix")
    gone.messages.create!(role: "user", content: "Qui est Fix ?")

    get book_chat_path(@book, kept)
    assert_select "meta[name=turbo-cache-control][content=no-cache]"
    assert_select "#confirm_dialog.confirm-dialog"
    assert_select "li#item_chat_#{gone.id} form[data-turbo-confirm][data-confirm-button=Supprimer][data-confirm-tone=danger]"
    gone_id = gone.id
    gone.destroy!

    # Page restaurée qui montrait la conversation supprimée
    get book_chat_path(@book, gone_id)
    assert_redirected_to book_chat_path(@book, kept)
    assert_equal "Cette conversation a été supprimée.", flash[:notice]

    # Suppression d'une ligne déjà supprimée : la ligne disparaît, sans erreur
    delete chat_path(gone_id), params: { current_chat_id: kept.id, book_id: @book.id },
                               headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }
    assert_response :success
    assert_match %(<turbo-stream action="remove" target="item_chat_#{gone_id}">), response.body

    # Suppression de la conversation ouverte, déjà supprimée : on rejoint la plus récente
    delete chat_path(gone_id), params: { current_chat_id: gone_id, book_id: @book.id }
    assert_redirected_to book_chat_path(@book, kept)
  end
end
