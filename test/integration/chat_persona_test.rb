require "test_helper"

# En-tête du chat : sélecteur de persona (Auteur | Narrateur | Personnage ▾), anti-spoiler et marque-page
# (paramètre lecteur/livre), étiquette de la persona au-dessus des réponses.
class ChatPersonaTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "persona-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in @user
    @graph, @data = finalized_graph!
    @graph.activate!
    @book = @graph.book
    @user.users_books.create!(book: @book)
    @chat = Chat.create!(book: @book, user: @user, title: "Le pari")
    @chapters = @graph.corpus_version.chapters.where.not(title: Chapter::PREAMBLE_TITLE).order(:position)
  end

  def turbo_stream_headers = { "Accept" => "text/vnd.turbo-stream.html, text/html" }
  def entry = UsersBook.find_by!(user: @user, book: @book)

  test "sélection persona : rangée titrée sous le titre du chat ; plus de thèmes « auteur » ni « personnage »" do
    get book_chat_path(@book, @chat)
    assert_select ".chat-app__header #chat_perspective", 0
    assert_select ".chat-app__header + .chat-app__persona .persona-title", "Qui vous répond ?"
    assert_select ".chat-app__persona #chat_perspective .persona-switch"
    assert_select ".chat-suggest__themes", text: /Échanger avec/, count: 0
    assert_select ".chat-suggest__themes", /Découvrir l'histoire/
  end

  test "liste des conversations : nouvelle conversation en icône" do
    get book_chats_path(@book)
    assert_select "form[action=?] button.chat-app__new-icon[aria-label='Nouvelle conversation'] .fa-plus", book_chats_path(@book)
  end

  test "en-tête : Narrateur actif par défaut, personnages proposés, anti-spoiler sans marque-page" do
    get book_chat_path(@book, @chat)
    assert_select "#chat_perspective .persona-switch" do
      assert_select ".persona-switch__option.is-active", text: /Narrateur/
      assert_select ".persona-switch__option", text: /Auteur/
      assert_select ".persona-switch__character .persona-menu form[action=?]", persona_chat_path(@chat)
      assert_select ".persona-menu .dropdown-item", text: @data[:fogg].name
    end
    assert_select ".spoiler-guard__toggle:not(.is-on)", text: /Anti-spoiler/
    assert_select ".spoiler-menu", text: /Où en êtes-vous dans le livre/
    assert_select ".spoiler-menu form[action=?] select[name=chapter] option", book_bookmark_path(@book), count: @chapters.size + 1
  end

  test "choisir un personnage : enregistré dans la conversation, en-tête mis à jour" do
    patch persona_chat_path(@chat), params: { kind: "character", entity_id: @data[:passepartout].id }, headers: turbo_stream_headers
    assert_response :success
    assert_match %(target="chat_perspective"), response.body
    persona = @chat.reload.setup["persona"]
    assert_equal ["character", @data[:passepartout].id, "Passepartout"], persona.values_at("kind", "entity_id", "name")
    assert_match(/is-active[^>]*>\s*<i class="fa-solid fa-user"/, response.body)

    patch persona_chat_path(@chat), params: { kind: "author" }, headers: turbo_stream_headers
    assert_equal({ "kind" => "author" }, @chat.reload.setup["persona"])
  end

  # --- Explorer : chaque interlocuteur a sa conversation ------------------------------------------------------
  def explorer_headers = turbo_stream_headers.merge("Turbo-Frame" => "explorer_chat")
  test "explorer : changer d'interlocuteur ouvre une page blanche, puis reprend la conversation là où elle en était" do
    @chat.messages.create!(role: "user", content: "Bonjour, narrateur")
    patch persona_chat_path(@chat), params: { kind: "author" }, headers: explorer_headers
    author_chat = @user.chats.find_by!("setup -> 'persona' ->> 'kind' = 'author'")
    assert_redirected_to book_chat_path(@book, author_chat)
    assert_not_equal @chat.id, author_chat.id
    assert_empty author_chat.messages
    assert_equal Chat::EXPLORER_ORIGIN, author_chat.setup["origin"]
    assert_nil @chat.reload.setup["persona"]
    author_chat.messages.create!(role: "user", content: "Pourquoi ce livre ?")
    patch persona_chat_path(author_chat), params: { kind: "narrator" }, headers: explorer_headers
    assert_redirected_to book_chat_path(@book, @chat)
    patch persona_chat_path(@chat), params: { kind: "author" }, headers: explorer_headers
    assert_redirected_to book_chat_path(@book, author_chat)
  end
  test "explorer : chaque personnage a sa conversation, et une page blanche est réutilisée" do
    assert_no_difference -> { Chat.count } do
      patch persona_chat_path(@chat), params: { kind: "character", entity_id: @data[:passepartout].id }, headers: explorer_headers
    end
    assert_redirected_to book_chat_path(@book, @chat)
    assert_equal "Passepartout", @chat.reload.setup.dig("persona", "name")
    @chat.messages.create!(role: "user", content: "Bonjour")
    patch persona_chat_path(@chat), params: { kind: "character", entity_id: @data[:fogg].id }, headers: explorer_headers
    fogg_chat = @user.chats.find_by!("setup -> 'persona' ->> 'entity_id' = ?", @data[:fogg].id.to_s)
    assert_not_equal @chat.id, fogg_chat.id
    patch persona_chat_path(fogg_chat), params: { kind: "character", entity_id: @data[:passepartout].id }, headers: explorer_headers
    assert_redirected_to book_chat_path(@book, @chat)
  end

  test "persona invalide ou histoire alternative : refusé" do
    patch persona_chat_path(@chat), params: { kind: "assistant" }, headers: turbo_stream_headers
    assert_response :unprocessable_entity
    # Personnage absent du graphe actif du livre
    patch persona_chat_path(@chat), params: { kind: "character", entity_id: 0 }, headers: turbo_stream_headers
    assert_response :unprocessable_entity

    alternative = Chat.create!(book: @book, user: @user, title: "Et si", mode: "alternative", alteration_type: "evenement")
    patch persona_chat_path(alternative), params: { kind: "author" }, headers: turbo_stream_headers
    assert_response :unprocessable_entity
    # Histoire alternative : pas de persona, mais ce qui change (mêmes boutons) et l'anti-spoiler
    get book_chat_path(@book, alternative)
    assert_select ".chat-app__persona .persona-title", "Qu'est-ce qui change ?"
    assert_select "#chat_perspective form[action=?]", persona_chat_path(alternative), count: 0
    assert_select "#chat_perspective .persona-switch__option.is-active", text: /Un événement/
    assert_select "#chat_perspective .spoiler-guard"
  end

  test "marque-page depuis le chat : paramètre lecteur/livre, anti-spoiler activé pour la conversation" do
    chapter = @chapters.first
    patch book_bookmark_path(@book), params: { chapter: chapter.position, chat_id: @chat.id }, headers: turbo_stream_headers
    assert_response :success
    assert_equal chapter.position, entry.reading_limit_chapter
    assert_equal true, @chat.reload.setup["spoiler_guard"]
    assert_match "Ch. #{chapter.title.sub(/\AChapitre\s+/i, "")}<", response.body

    # Désactivé pour cette conversation : le marque-page reste enregistré
    patch spoiler_guard_chat_path(@chat), params: { enabled: "0" }, headers: turbo_stream_headers
    assert_equal false, @chat.reload.setup["spoiler_guard"]
    assert_equal chapter.position, entry.reading_limit_chapter
    refute Roman::Rag::Perspective.for(@chat).limited?

    # Une nouvelle conversation reprend le marque-page (anti-spoiler actif par défaut)
    other = Chat.create!(book: @book, user: @user, title: "Autre")
    get book_chat_path(@book, other)
    assert_select ".spoiler-guard__toggle.is-on", text: /Ch\./
  end

  test "marque-page : chapitre inexistant refusé ; vide = retiré ; livre hors bibliothèque ajouté" do
    patch book_bookmark_path(@book), params: { chapter: 999 }, headers: turbo_stream_headers
    assert_response :unprocessable_entity

    entry.update!(reading_limit_chapter: @chapters.first.position)
    patch book_bookmark_path(@book), params: { chapter: "" }, as: :json
    assert_nil entry.reading_limit_chapter

    entry.destroy!
    patch book_bookmark_path(@book), params: { chapter: @chapters.first.position }, as: :json
    assert_response :success
    assert_equal @chapters.first.position, entry.reading_limit_chapter
  end

  test "réponse étiquetée par sa persona" do
    @chat.messages.create!(role: "user", content: "Qui es-tu ?")
    @chat.messages.create!(role: "assistant", content: "Je suis Passepartout.",
                           persona: { "kind" => "character", "label" => "Passepartout", "reading_limit_chapter" => 1 })
    get book_chat_path(@book, @chat)
    assert_select ".message--assistant .message__persona", text: /Passepartout/
    assert_select ".message__persona .fa-bookmark"
  end

  test "question envoyée : la réponse en attente porte déjà la persona (l'étiquette ne décale pas la réponse)" do
    @chat.update!(setup: { "persona" => Roman::Rag::Perspective.setup_value("author") })
    assert_enqueued_jobs 1, only: ChatResponseJob do
      post chat_messages_path(@chat), params: { message: { content: "Quelle était votre intention ?" } },
                                      headers: turbo_stream_headers
    end
    waiting = @chat.messages.where(role: "assistant").last
    assert_equal({ "kind" => "author", "label" => "L'auteur" }, waiting.persona)
    assert_match "message__persona", response.body
    # Attente à la voix de la persona : le vrai nom de l'auteur
    assert_match "#{@book.author.full_name} réfléchit…", response.body
    assert_no_match "L'assistant réfléchit", response.body
  end

  test "attente : le narrateur, un personnage, ou le conteur d'une histoire alternative réfléchit" do
    narrator = @chat.messages.create!(role: "assistant", content: "", persona: { "kind" => "narrator", "label" => "Le narrateur" })
    character = @chat.messages.create!(role: "assistant", content: "", persona: { "kind" => "character", "label" => "Passepartout" })
    get book_chat_path(@book, @chat)
    assert_select "#message_#{narrator.id} .message__thinking", text: /Le narrateur réfléchit…/
    assert_select "#message_#{character.id} .message__thinking", text: /Passepartout réfléchit…/

    alternative = Chat.create!(book: @book, user: @user, title: "Et si", mode: "alternative", alteration_type: "evenement")
    alternative.messages.create!(role: "user", content: "Et si Fogg perdait ?")
    alternative.messages.create!(role: "assistant", content: "")
    get book_chat_path(@book, alternative)
    assert_select ".message__thinking", text: /Le conteur imagine la suite…/
  end

  test "citations : extrait du livre reconnaissable ; note des histoires alternatives à part" do
    @chat.messages.create!(role: "assistant", content: "**Fogg est précis.**\n\n> Phileas Fogg était un homme réglé.\n\n" \
                                                       "> **Ce qui a changé :** Fogg manque le train.")
    get book_chat_path(@book, @chat)
    assert_select "blockquote.message-quote--excerpt", text: "Phileas Fogg était un homme réglé."
    assert_select "blockquote.message-quote--note strong", text: "Ce qui a changé :"
  end

  # --- Sources d'une réponse -----------------------------------------------------------------------------------

  def answer_with_sources!(persona: {})
    @chat.messages.create!(role: "user", content: "Qui est Passepartout ?")
    answer = @chat.messages.create!(role: "assistant", content: "**Le domestique de Fogg.**", persona: persona)
    micros = @data[:micros]
    # Rangs dans l'ordre d'enregistrement (extraits, puis faits), étiquettes dans l'ordre du prompt
    MessageSource.create!(message: answer, graph_version: @graph, source_type: "chunk", chunk: micros[1], rank: 1,
                          rerank_score: 0.9, final_score: 0.87, channels: { label: "S1" })
    MessageSource.create!(message: answer, graph_version: @graph, source_type: "chunk", chunk: micros[0], rank: 2,
                          rerank_score: 0.6, final_score: 0.55, channels: { label: "S2" })
    MessageSource.create!(message: answer, graph_version: @graph, source_type: "relation", relation: @data[:relation],
                          rank: 3, final_score: 0.7, channels: { label: "F1" })
    answer
  end

  test "sources : bouton sous la réponse, tiroir de références dans l'ordre du contexte, sans donnée technique" do
    answer = answer_with_sources!
    get book_chat_path(@book, @chat)
    assert_select "#message_#{answer.id} .message-actions a[href=?][data-turbo-frame=source_drawer]",
                  sources_chat_message_path(@chat, answer), text: /Sources/
    assert_select "dialog.source-drawer"

    get sources_chat_message_path(@chat, answer)
    assert_response :success
    assert_select "turbo-frame#source_drawer .answer-sources" do
      assert_select "details.answer-sources__group[open]", count: 2
      assert_select ".answer-sources__group-title", text: /Extraits du livre\s*2/
      assert_select ".answer-source[data-controller=clamp] .answer-source__body.is-clamped"
      assert_select ".answer-source__toggle[data-action='clamp#toggle']", text: "Afficher la suite"
      texts = css_select(".answer-source--passage .answer-source__text").map { |n| n.text.strip }
      assert_equal [@data[:micros][1].content.strip, @data[:micros][0].content.strip], texts
      assert_select ".answer-source--fact .answer-source__title", text: "Passepartout — #{@data[:relation].predicate.label} — Phileas Fogg"
      assert_select ".answer-source__location", text: /Chapitre|p\./
    end
    # Aucune donnée technique dans le tiroir (le reste de la page contient le SVG du compagnon : opacités 0.9…)
    assert_no_match(/0\.87|0\.9|rerank|score|S1|F1/, css_select("turbo-frame#source_drawer").to_html)
  end

  test "sources : réponse sans source (pas de bouton) ; conversation d'un autre lecteur introuvable" do
    @chat.messages.create!(role: "user", content: "Recette ?")
    answer = @chat.messages.create!(role: "assistant", content: Roman::Rag::Answerer::NO_ANSWER)
    get book_chat_path(@book, @chat)
    assert_select "#message_#{answer.id} .message-actions a", text: /Sources/, count: 0

    other = User.create!(email: "autre-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in other
    get sources_chat_message_path(@chat, answer)
    assert_response :not_found
  end
end
