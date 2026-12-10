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

    test "univers sans activité : présentation du roman et trois portes d'exploration" do
    get universe_book_path(@book)

    assert_response :success
    assert_select ".universe--merged"
    assert_select ".universe-hero__title", text: @book.title
    assert_select ".universe-summary__text", text: /tour du monde/
    assert_select ".universe-hero__cover-wrap .universe-hero__cover"
    assert_select ".universe-body--fresh"
    assert_select ".universe-resume h2", text: "Votre exploration commence ici"

    assert_select ".door-list form[action=?]", book_chats_path(@book)
    assert_select ".door--explorer[href=?]", book_graph_path(@book), text: /Phileas Fogg|Passepartout/
    # « Imaginer une autre trajectoire » : l'onglet « Et si… ? » du chat de l'Explorer (l'écran What If est masqué)
    assert_select ".door--what-if[href=?]", book_graph_path(@book, what_if: 1)
    assert_select "a[href=?]", book_what_if_path(@book), count: 0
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
    assert_select cards[0], ".activity-card__kind", text: /Discussion/
    assert_select cards[0], ".activity-card__meta", text: /Aujourd'hui.*2 messages/m
    assert_select cards[0], ".activity-card__preview", text: "Fogg est un homme méthodique, attaché à la précision."

    assert_select cards[1], ".activity-card__kind", text: "Et si...?"
    assert_select cards[1], ".activity-card__meta", text: /Un événement.*Il y a 2 jours/m

    assert_select cards[2], ".activity-card__title", text: "Autour de Passepartout"
    assert_select cards[2], ".activity-card__meta", text: /Explorer.*2 entités et 1 lien consultés/m
    assert_select cards[2], ".activity-card__link[href=?]", book_graph_path(@book)
  end

  test "navigation : livre actif, couverture vers la fiche, Chat / Explorer (menu « Et si… ? » masqué), Bibliothèque seule" do
    get universe_book_path(@book)
    assert_select ".nav-universe__cover-link[href=?]", book_path(@book)
    assert_select ".nav-universe__titles.is-active[href=?]", universe_book_path(@book)
    # Mini-barre : la couverture du lien vers l'univers (la couverture vers la fiche y est masquée)
    assert_select ".nav-universe__titles .nav-universe__mini"
    assert_select ".nav-universe .app-navbar__tab", text: "Discussion"
    assert_select ".nav-universe .app-navbar__tab[href=?]", book_graph_path(@book), text: "Explorer"
    assert_select ".nav-universe .app-navbar__tab", text: "Et si...?", count: 0
    assert_select ".app-navbar__tab", text: "Catalogue", count: 0

    # Le livre actif reste rappelé ailleurs dans l'application (dernier univers ouvert)
    get books_path
    assert_select ".nav-universe__title", text: @book.title
  end

  test "navigation : Chat reprend la dernière conversation ; Explorer absent sans graphe finalisé" do
    chat = Chat.create!(book: @book, user: @user, title: "Le pari")
    chat.messages.create!(role: "user", content: "Le pari ?")
    get book_chat_path(@book, chat)
    assert_select ".nav-universe .app-navbar__tab.is-active[href=?]", book_chat_path(@book, chat), text: "Discussion"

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

  test "fiche du livre en bibliothèque : redirection vers son univers" do
    get book_path(@book)

    assert_redirected_to universe_book_path(@book)

    follow_redirect!

    assert_response :success
    assert_select ".universe--merged"
    assert_select ".universe-hero__title", text: @book.title
  end

    test "page du chat : historique accessible depuis la page du roman" do
    chat = Chat.create!(book: @book, user: @user, title: "Le pari")
    chat.messages.create!(role: "user", content: "Le pari ?")

    older = Chat.create!(book: @book, user: @user, title: "Passepartout")
    older.messages.create!(role: "user", content: "Qui est Passepartout ?")

    get book_chat_path(@book, chat)

    # Historique accessible depuis la navigation du roman
    assert_select ".nav-universe a.app-navbar__tab[href=?]",
                  universe_book_path(@book, anchor: "universe-resume-title"),
                  text: "Historique"

    # Aucun ancien tiroir d'historique
    assert_select ".nav-history", count: 0
    assert_select ".chat-app__sidebar", count: 0

    # En-tête de la conversation
    assert_select ".chat-app__header h1#chat_title", text: "Le pari"

    # Compagnon de lecture
    assert_select "body > #companion.companion[data-turbo-permanent][data-controller=companion] svg[data-state=neutral]", count: 1
    assert_select ".chat-app__header .companion", count: 0

    assert_select ".chat-app[data-what-if=false]"
    assert_select ".chat-app__header .chat-app__cover, .chat-app__header .btn-story", count: 0
    assert_select ".chat-app__header form[action=?] button[aria-label=?]",
                  book_chats_path(@book), "Nouvelle conversation"

    # Historique des activités sur la page du roman
    get universe_book_path(@book)

    assert_select ".nav-history", count: 0
    assert_select "#universe-resume-title", text: "Reprendre là où vous en étiez"

    assert_select ".activity-card--chat" do
      assert_select "a[href=?]", book_chat_path(@book, chat)
      assert_select "a[href=?]", book_chat_path(@book, older)
      assert_select "form[action=?] input[name=from_history][value='1']", chat_path(older)
    end

    assert_select "body > #companion[data-turbo-permanent]", count: 1
  end

  test "histoire alternative : historique accessible depuis la page du roman" do
    alternative = Chat.create!(
      book: @book,
      user: @user,
      title: "Et si…",
      mode: "alternative",
      alteration_type: "evenement"
    )

    alternative.messages.create!(
      role: "user",
      content: "Et si Fogg perdait ?"
    )

    get book_chat_path(@book, alternative)

    # Menu « Et si… ? » masqué : l'histoire alternative est une conversation du chat
    assert_select ".app-navbar__tab.is-active", text: "Discussion"

    assert_select ".nav-universe a.app-navbar__tab[href=?]",
                  universe_book_path(@book, anchor: "universe-resume-title"),
                  text: "Historique"

    assert_select ".nav-history", count: 0

    # Le compagnon reconnaît une histoire alternative
    assert_select ".chat-app[data-what-if=true]"

    # L'histoire alternative apparaît dans l'historique du roman
    get universe_book_path(@book)

    assert_select ".activity-card--what-if a[href=?]",
                  book_chat_path(@book, alternative)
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

  test "Explorer : la conversation commencée dans son chat se reprend depuis l'historique, avec ses messages" do
    get book_graph_path(@book)
    chat = @user.chats.discussions.find_by!(book: @book)
    assert chat.explorer?

    chat.messages.create!(role: "user", content: "Qui accompagne Fogg ?")
    chat.messages.create!(role: "assistant", content: "Passepartout, son valet.")
    ExplorationEvent.create!(user: @user, book: @book, graph_version: @graph, kind: "entity_opened",
                             entity: @data[:passepartout])

    get universe_book_path(@book)
    cards = css_select(".activity-card--explorer")
    assert_equal 1, cards.size, "la séance et sa conversation ne font qu'une activité"
    assert_select cards[0], ".activity-card__link[href=?]", book_graph_path(@book, chat: chat.id)
    assert_select cards[0], ".activity-card__meta", text: /2 messages · 1 entité consultée/

    get book_graph_path(@book, chat: chat.id)
    assert_select ".explorer__chat", text: /Qui accompagne Fogg \?/
    assert_select ".explorer__chat", text: /Passepartout, son valet\./

    # « Nouvelle conversation » depuis le chat de l'Explorer : elle reste une conversation de l'Explorer
    post book_chats_path(@book), params: { origin: Chat::EXPLORER_ORIGIN }
    assert @user.chats.discussions.where.missing(:messages).sole.explorer?
    # Depuis le Chat : la page blanche réutilisée redevient une conversation du Chat
    post book_chats_path(@book)
    assert_not @user.chats.discussions.where.missing(:messages).sole.explorer?
  end

  test "Explorer : la frise reçoit le marque-page enregistré du lecteur" do
    UsersBook.find_by!(user: @user, book: @book).update!(reading_limit_chapter: 1)
    get book_graph_path(@book)
    assert_select ".graph[data-book-strip-saved-value='1'][data-book-strip-bookmark-url-value=?]", book_bookmark_path(@book)
  end

  test "Explorer : le marque-page désactivé le reste au rechargement, sans perdre le chapitre enregistré" do
    UsersBook.find_by!(user: @user, book: @book).update!(reading_limit_chapter: 1)
    get book_graph_path(@book)
    assert_select ".graph[data-book-strip-active-value='true']"

    patch book_bookmark_path(@book), params: { active: "0" }, as: :json
    assert_response :no_content
    assert_equal 1, UsersBook.find_by!(user: @user, book: @book).reading_limit_chapter
    get book_graph_path(@book)
    assert_select ".graph[data-book-strip-saved-value='1'][data-book-strip-active-value='false']"
    assert_select "turbo-frame#story_sheet[src=?]", book_story_path(@book)

    # Le choix vit dans un cookie à part, que les autres réponses (carte, résumé) ne réécrivent pas
    get api_v1_work_graph_path(@book)
    assert_nil response.cookies["explorer_bookmark_off_#{@user.id}"]
    assert_equal @book.id.to_s, cookies["explorer_bookmark_off_#{@user.id}"]

    patch book_bookmark_path(@book), params: { active: "1" }, as: :json
    get book_graph_path(@book)
    assert_select ".graph[data-book-strip-active-value='true']"
    assert_select "turbo-frame#story_sheet[src=?]", book_story_path(@book, bookmark: 1)
  end

    test "conversation supprimée entre-temps : récupération et confirmation depuis l'historique" do
    kept = Chat.create!(book: @book, user: @user, title: "Le pari")
    kept.messages.create!(role: "user", content: "Le pari ?")

    gone = Chat.create!(book: @book, user: @user, title: "Fix")
    gone.messages.create!(role: "user", content: "Qui est Fix ?")

    # La page du chat ne doit pas être restaurée depuis le cache Turbo
    get book_chat_path(@book, kept)

    assert_select "meta[name=turbo-cache-control][content=no-cache]"
    assert_select "#confirm_dialog.confirm-dialog"

    # Le formulaire de suppression se trouve dans l'historique du roman
    get universe_book_path(@book)

    assert_select "#confirm_dialog.confirm-dialog"

    assert_select ".activity-card form[action=?][data-turbo-confirm][data-confirm-button=Supprimer][data-confirm-tone=danger]",
                  chat_path(gone) do
      assert_select "input[name=from_history][value='1']"
    end

    gone_id = gone.id
    gone.destroy!

    # Ouverture d'une conversation supprimée entre-temps
    get book_chat_path(@book, gone_id)

    assert_redirected_to book_chat_path(@book, kept)
    assert_equal "Cette conversation a été supprimée.", flash[:notice]

    # Suppression depuis l'historique d'une conversation déjà supprimée
    delete chat_path(gone_id), params: {
      book_id: @book.id,
      from_history: "1"
    }

    assert_redirected_to universe_book_path(
      @book,
      anchor: "universe-resume-title"
    )

    follow_redirect!

    assert_select ".activity-card a[href=?]",
                  book_chat_path(@book, gone_id), count: 0

    assert_select ".activity-card a[href=?]",
                  book_chat_path(@book, kept)

    # Suppression de la conversation ouverte, déjà supprimée
    delete chat_path(gone_id), params: {
      current_chat_id: gone_id,
      book_id: @book.id
    }

    assert_redirected_to book_chat_path(@book, kept)
  end
end
