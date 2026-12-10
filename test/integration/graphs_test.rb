require "test_helper"

# Page du graphe et fiche d'une entité (le dessin, lui, est fait par graph_controller.js).
class Roman::GraphsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    @user = User.create!(email: "graphe-#{SecureRandom.hex(3)}@example.com", password: "password123", admin: true)
    sign_in @user
  end

  test "la page donne au contrôleur Stimulus des adresses valides" do
    get book_graph_path(@book)
    assert_response :success
    graph = css_select("[data-controller~=graph]").sole
    assert_select ".explorer__entity turbo-frame#entity_sheet[data-graph-target=sheet]:not([src])"
    assert_select ".explorer__sheet turbo-frame#story_sheet[data-graph-target=storySheet]"
    get graph["data-graph-data-url-value"], params: { types: "character,location", nodes: 20 }
    assert response.parsed_body["nodes"].any?
    get graph["data-graph-entity-url-value"].sub("ENTITY_ID", @fogg.id.to_s)
    assert_response :success
  end

  test "fiche : voisins à ajouter au graphe (double-clic sur l'entité)" do
    get book_entity_path(@book, @fogg), params: { limit: 2 }
    sheet = css_select("turbo-frame#entity_sheet [data-graph-target=entity]").sole
    assert_equal @fogg.id.to_s, sheet["data-entity-id"]
    neighbours = JSON.parse(sheet["data-neighbours"])
    ids = neighbours["nodes"].pluck("id")
    assert_includes ids, @fogg.id
    assert_equal ids.uniq, ids
    assert_equal 2, neighbours["edges"].size
    assert neighbours["edges"].all? { |edge| ids.include?(edge["source"]) && ids.include?(edge["target"]) }
  end

  test "fiche : questions adaptées au type, les questions déjà résolues d'abord" do
    chat = @user.chats.create!(book: @book, title: "Test", mode: "discussion")
    answerer = Roman::Rag::Answerer.new(chat)
    Roman::Rag::QuestionJournal.record("Que veut Phileas Fogg ?", answerer.call("Que veut Phileas Fogg ?"), answerer)
    get book_entity_path(@book, @fogg)
    assert_select "form[action=?][data-explorer-ask] input[name=question][value=?]", book_chats_path(@book),
                  "Qui est Phileas Fogg et quel est son rôle dans le roman ?"
    questions = css_select(".entity-sheet .graph-question").map { |item| item.text.squish }
    assert_select "a.graph-question[href=?]", book_chat_path(@book, chat)
    assert_equal "Que veut Phileas Fogg ? · rouvrir", questions.first
    assert_includes questions, "Qui est Phileas Fogg et quel est son rôle dans le roman ?"

    get book_entity_path(@book, @graph.entities.find_by!(name: "Suez"))
    assert_select ".graph-question", /Que se passe-t-il au lieu « Suez »/
    assert_select ".graph-question", text: /Qui est/, count: 0
  end

  test "fiche : suggestions de questions présentées comme dans le chat (fermées par défaut, titre, ampoule, pictos, flèche)" do
    get book_entity_path(@book, @fogg)
    assert_select ".entity-suggest details:not([open]) > summary h3", "Suggestions de questions"
    assert_select ".entity-suggest__chevron", count: 0
    # Au dépliage, la fiche défile jusqu'aux questions (entity_suggest_controller.js)
    assert_select ".entity-suggest details[data-controller='entity-suggest'][data-action='toggle->entity-suggest#reveal']"
    assert_select ".entity-suggest__panel[data-entity-suggest-target='panel']"
    assert_select ".entity-suggest__toggle[data-tooltip=?] .fa-lightbulb", "Suggestion"
    assert_select ".entity-suggest__panel .graph-question .entity-suggest__arrow"
    icons = css_select(".entity-suggest__panel .graph-question > i:first-child").map { |icon| icon["class"] }
    assert_match(/fa-user/, icons[0])
    assert_match(/fa-book-open/, icons[1])
    assert_match(/fa-globe/, icons[2])
  end

  test "question de la fiche : conversation du chat du livre, question pré-remplie mais pas envoyée" do
    question = "Qui est Phileas Fogg et quel est son rôle dans le roman ?"
    assert_no_difference -> { Message.count } do
      post book_chats_path(@book), params: { question: question }
    end
    chat = @user.chats.where(book: @book, mode: "discussion").sole
    assert_redirected_to book_chat_path(@book, chat, question: question)
    follow_redirect!
    assert_select "textarea[name='message[content]']", text: question
  end

  test "carte : nombre d'entités par type (les plus citées de chaque type), 0 retire le type" do
    get api_v1_work_graph_path(@book), params: { counts: "character:1,location:0,inconnu:5" }
    nodes = response.parsed_body["nodes"]
    assert_equal ["character"], nodes.pluck("type").uniq
    assert_equal 1, nodes.size
    assert_equal @fogg.id, nodes.sole["id"], "le personnage le plus cité"

    get api_v1_work_graph_path(@book), params: { counts: "character:50,location:50" }
    types = response.parsed_body["types"]
    expected = types.slice("character", "location").values.sum
    assert_equal expected, response.parsed_body["nodes"].size
  end

  test "Explorer : frise escamotable en tête, puis information, chat et carte masquable ; consignes et filtres à la demande" do
    get book_graph_path(@book)
    assert_select ".explorer .explorer__story .book-strip"
    assert_select ".book-strip__title", "Voyage au fil du récit"
    assert_select ".book-strip__description", 0
    assert_select ".book-strip__label", 0
    assert_select ".book-strip__caption", 0
    story_chapters = @graph.corpus_version.chapters.reject(&:preamble?)
    assert_select ".book-strip__bar[title]", story_chapters.size
    assert_select ".book-strip__bar .presence__bar", story_chapters.count(&:leaf?)
    assert_select ".book-strip__bar .book-strip__marker.fa-bookmark", story_chapters.count(&:leaf?)
    assert_select ".book-strip__bars[data-book-strip-target=bars]", 1
    assert_select ".book-strip__orientation", 0
    assert_select ".book-strip__bookmark[data-book-strip-target=bookmark][aria-pressed=false] i.fa-bookmark"
    assert_select ".book-strip__clear[data-book-strip-target=clear][aria-label='Afficher tout le livre'] i.fa-eraser"
    assert_select ".explorer .explorer__map svg[data-graph-target=svg]"
    assert_select ".explorer .explorer__sheet turbo-frame#story_sheet"
    assert_select ".explorer__sheet > .explorer__sheet-toolbar .explorer__max--corner"
    assert_select ".explorer .explorer__chat turbo-frame#explorer_chat"
    # Filtres derrière un bouton discret, en haut à droite de la carte ; ni légende ni mode d'emploi
    assert_select ".graph-legend, .graph-help", 0
    assert_select ".explorer__map .graph__overlay--end details.graph-filter-drawer:not([open]) > summary", /Filtres/
    assert_select ".explorer__map .graph-filter-drawer .graph-filters input[type=checkbox][data-graph-target=typeToggle]",
                  GraphsHelper::ENTITY_TYPES.size
    assert_select ".graph-filters__active-count[data-active-count]", GraphsHelper::ENTITY_TYPES.size
    assert_select ".graph-filters__links > summary.graph-filters__links-toggle", text: /Liens/
    assert_select ".graph-filters__links [data-graph-target=linkCount]", 1
    # Un curseur replié derrière le chevron de chaque type, un pour les liens.
    assert_select ".explorer__map .graph-filter-drawer .graph-filters__item details.graph-filters__slider:not([open])",
                  GraphsHelper::ENTITY_TYPES.size
    assert_select ".graph-filters__slider-toggle i.fa-chevron-down", GraphsHelper::ENTITY_TYPES.size
    assert_select ".graph-filters__links-toggle i.fa-chevron-down", 1
    assert_select ".explorer__map .graph-filter-drawer .graph-filters__item input[type=range][data-graph-target=count]",
                  GraphsHelper::ENTITY_TYPES.size
    assert_select ".explorer__map .graph-filter-drawer .graph-filters input[data-graph-target=range]", 1
    assert_select ".graph-filters", text: /onfiance|Développer/, count: 0
    assert_select ".graph__legend, .book-strip__help:not(:empty)", 0
    # Disposition : frise, puis information, chat et carte, dans cet ordre ; frise escamotable, carte masquable
    assert_select ".explorer[data-controller~=explorer-layout]"
    zones = css_select(".explorer > .explorer__zone").map { |zone| zone["class"][/explorer__(story|sheet|chat|map|entity)/, 1] }
    assert_equal %w[story sheet chat map entity], zones
    assert_select ".book-strip__actions button.explorer__map-toggle[data-action='explorer-layout#toggleMap'][aria-pressed=true]"
    assert_select ".explorer__story-toggle", 0
    assert_select ".explorer__map .graph__overlay--end button[data-action='explorer-layout#toggleMap']"
    assert_select ".explorer-chat__tall, .explorer__map-rail", 0
    actions = css_select(".explorer").sole["data-action"]
    assert_includes actions, "graph:opened->explorer-layout#showSheet"
    assert_includes actions, "exploration:map@window->explorer-layout#expandMap"
    assert_not_includes actions, "chatSubmit"
    assert_select ".explorer__story button[data-action='explorer-layout#maximize']", 0
    %w[map sheet chat].each do |zone|
      assert_select ".explorer__#{zone} button[data-action='explorer-layout#maximize']", 1
    end
    # Barre latérale redimensionnable
    assert_select ".app-navbar button.app-navbar__resize[role=separator]"
  end

  test "chat de l'Explorer : page blanche réutilisée, hors des historiques, même formulaire que le Chat" do
    assert_difference -> { @user.chats.count }, 1 do
      get book_graph_path(@book)
      get book_graph_path(@book)
    end
    chat = @user.chats.discussions.where(book: @book).sole
    assert_select "turbo-frame#explorer_chat form[action=?] textarea[name='message[content]']", chat_messages_path(chat)
    assert_select "turbo-frame#explorer_chat turbo-cable-stream-source"
    assert_select "#chat_perspective"
    assert_select "turbo-frame#explorer_chat[data-action*='graph:opened@window->explorer-chat#promoteCharacter']"
    assert_select ".persona-menu template[data-explorer-chat-target=characterOptionTemplate] form[action=?]",
                  persona_chat_path(chat)
  end

  test "chat de l'Explorer : une conversation se rouvre dans le cadre, en version compacte" do
    chat = @user.chats.create!(book: @book, title: "Le pari", mode: "discussion")
    chat.messages.create!(role: "user", content: "Pourquoi ce pari ?")
    get book_chat_path(@book, chat), headers: { "Turbo-Frame" => "explorer_chat" }
    assert_response :success
    assert_select "turbo-frame#explorer_chat .explorer-chat__head", /Le pari/
    assert_select "turbo-frame#explorer_chat #messages", /Pourquoi ce pari/
    assert_select "turbo-frame#explorer_chat a[href=?][data-turbo-frame=_top]", book_chat_path(@book, chat)
    assert_select ".chat-app", 0

    get book_graph_path(@book, chat: chat.id)
    assert_select "turbo-frame#explorer_chat #messages", /Pourquoi ce pari/
  end

  test "fiche : seulement son nom et les suggestions de questions, ni nombre de mentions ni présence au fil du roman" do
    get book_entity_path(@book, @fogg)
    assert_select ".entity-sheet__head .source-title", /Phileas Fogg/
    assert_select ".entity-sheet__head", text: /mention/, count: 0
    assert_select ".entity-sheet .presence", 0
    sections = css_select(".entity-sheet > .entity-sheet__section")
    assert_equal 1, sections.size
    assert_match(/Suggestions de questions/, sections[0].text)
    assert_select ".entity-sheet__nature, .entity-sheet__actions, .entity-sheet__more, .entity-sheet__links", 0
  end

  test "fiche d'un personnage : sa présentation par le pipeline narratif, masquée (et signalée) au-delà du marque-page" do
    Roman::Narrative::Builder.call(@graph)
    profile = CharacterProfile.active_for(@graph, @fogg.id)
    get book_entity_path(@book, @fogg)
    sections = css_select(".entity-sheet > .entity-sheet__section")
    assert_equal 2, sections.size
    assert_includes sections[0]["class"], "entity-sheet__nature"
    assert_select ".entity-sheet__nature .entity-sheet__role", profile.role_label
    assert_select ".entity-sheet__nature .entity-sheet__lead", profile.summary

    UsersBook.find_or_create_by!(user: @user, book: @book).update!(reading_limit_chapter: profile.spoiler_chapter - 1)
    get book_entity_path(@book, @fogg), params: { bookmark: "1" }
    assert_select ".entity-sheet__nature .entity-sheet__lead", 0
    assert_select ".entity-sheet__nature", text: /dévoile la suite du livre/, count: 1
    assert_no_match profile.summary, response.body
    assert_no_match(/chapitre #{profile.spoiler_chapter}\b/, response.body, "le chapitre dévoilé n'est pas nommé")
    get book_entity_path(@book, @fogg)
    assert_select ".entity-sheet__nature", 1, "marque-page inactif dans l'Explorer : la fiche reste visible"

    get book_entity_path(@book, @graph.entities.find_by!(name: "Suez"))
    assert_select ".entity-sheet__nature", 0
  end

  test "frise : une barre par chapitre ; la zone d'information s'ouvre sur le récit" do
    get book_graph_path(@book)
    chapters = @corpus_chapters = @graph.corpus_version.chapters.where.not(title: Chapter::PREAMBLE_TITLE).order(:position)
    assert_equal chapters.pluck(:position).map(&:to_s), css_select(".book-strip__bar").pluck("data-position")
    assert_select "turbo-frame#story_sheet[src=?]", book_story_path(@book)
  end

  test "le récit : synopsis du livre entier, résumé d'un chapitre, ou des chapitres choisis" do
    get book_story_path(@book)
    assert_select "turbo-frame#story_sheet .story-card", /Synopsis/

    chapter = @graph.corpus_version.chapters.where.not(title: Chapter::PREAMBLE_TITLE).order(:position).first
    get book_story_path(@book, from: chapter.position, to: chapter.position)
    assert_select ".story-card .source-title", /Chapitre/
    assert_select ".story-card", text: /Synopsis/, count: 0
    assert_select ".story-card .story-prose .story-prose__lead", /Résumé/
  end

  test "le récit : le résumé seul, sans onglets ni consigne" do
    get book_story_path(@book)
    assert_select ".story-card .story-prose"
    assert_select ".story-tabs, .story-panel, .story-card__hint", 0
  end

  test "le récit, plusieurs chapitres : un résumé à la fois, flèches pour passer de l'un à l'autre" do
    chapters = @graph.corpus_version.chapters.where.not(title: Chapter::PREAMBLE_TITLE).order(:position).to_a
    skip "un seul chapitre dans le corpus de test" if chapters.size < 2
    get book_story_path(@book, from: chapters.first.position, to: chapters.last.position)
    assert_select ".story-card__sticky .story-card__nav[aria-label='Navigation entre les chapitres']"
    assert_select ".story-card__nav [data-story-target=title]"
    assert_select ".story-card [data-controller=story] [data-story-target=chapter]", chapters.size
    assert_select "[data-story-target=chapter]:not([hidden])", 1
    assert_select "button[data-action='story#previous']"
    assert_select "button[data-action='story#next']"
    assert_select "details", 0
  end

  test "le récit, marque-page actif : jamais de synopsis ni de chapitre au-delà du dernier chapitre lu" do
    get book_story_path(@book, bookmark: 1)
    assert_select ".story-card", /Où en êtes-vous/

    chapters = @graph.corpus_version.chapters.where.not(title: Chapter::PREAMBLE_TITLE).order(:position).to_a
    UsersBook.find_or_create_by!(user: @user, book: @book).update!(reading_limit_chapter: chapters.first.position)
    get book_story_path(@book, bookmark: 1, from: chapters.first.position, to: chapters.last.position)
    assert_select ".story-card", text: /Synopsis/, count: 0
    assert_select ".story-card .source-title", "Chapitre #{chapters.first.title.delete_prefix('Chapitre ')}"
    if chapters.size > 1
      assert_select ".story-card", text: /Chapitre #{chapters.last.title.delete_prefix('Chapitre ')}\b/, count: 0
    end

    get book_graph_path(@book)
    assert_select "turbo-frame#story_sheet[src=?]", book_story_path(@book, bookmark: 1)
  end

  test "carte : recherche d'une entité à côté des filtres, chaque type activé par sa seule case à cocher" do
    get book_graph_path(@book)
    assert_select ".explorer__map .graph__filters .graph-search[role=search]" do
      assert_select "input[type=search][data-graph-target=search][role=combobox][aria-controls=graph_search_results]"
      assert_select "input[data-action*='input->graph#search'][data-action*='keydown->graph#searchKey']"
      assert_select "ul#graph_search_results[role=listbox][data-graph-target=searchResults][hidden]"
    end
    GraphsHelper::ENTITY_TYPES.each do |type, label|
      assert_select ".graph-filters__type--#{type}" do
        assert_select "input[type=checkbox][data-type=#{type}][data-graph-target=typeToggle][data-action='change->graph#filterType']"
        assert_select ".graph-filters__name", text: label
      end
    end
    # La pastille colorée n'est plus un bouton : seul la case à cocher change le filtre
    assert_select ".graph-filters__type button, .graph-filters__toggle", 0
  end

  test "fiche limitée aux chapitres choisis : ni nombre de mentions ni frise de présence" do
    get book_entity_path(@book, @fogg), params: { chapter_from: 1, chapter_to: 1 }
    assert_response :success
    assert_select ".entity-sheet__head h2", /Phileas Fogg/
    assert_select ".entity-sheet__head", text: /mention|chapitres choisis/, count: 0
    assert_select ".entity-sheet .presence", count: 0
  end

  test "l'entité d'un autre livre est introuvable" do
    other, = finalized_graph!
    other.activate!
    get book_entity_path(other.book, @fogg)
    assert_response :not_found
  end

  test "Explorer ouvert aux lecteurs (graphe finalisé) : page, fiche, carte, données et gestes ; lien sur la fiche" do
    sign_in User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get book_graph_path(@book)
    assert_response :success
    get book_entity_path(@book, @fogg)
    assert_response :success
    get book_exploration_path(@book)
    assert_response :success
    get "/api/v1/works/#{@book.id}/graph"
    assert_response :success
    post "/api/v1/works/#{@book.id}/exploration", params: { events: [{ kind: "entity_opened", entity_id: @fogg.id }] },
                                                  as: :json
    assert_response :success
    get book_path(@book)
    assert_select "a[href=?]", book_graph_path(@book)
  end

  test "livre en cours d'import d'un autre lecteur : Explorer introuvable" do
    reader = User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in reader
    @book.update!(metadata: { "import" => { "state" => "processing" } })
    get book_graph_path(@book)
    assert_response :not_found
    sign_in reader # une réponse 404 ne renvoie pas le cookie de session
    get "/api/v1/works/#{@book.id}/graph"
    assert_response :not_found
  end

  test "livre sans graphe actif : retour à la page du livre" do
    book = roman_book!
    get book_graph_path(book)
    assert_redirected_to book_path(book)
  end

  test "frise avec partie : marqueur visuel is-part, résumé de partie et périmètre graphe étendu aux sous-chapitres" do
    pdf = TinyPdf.write(Rails.root.join("tmp/roman_graph_part_#{SecureRandom.hex(4)}.pdf").to_s,
                        [["PREMIERE PARTIE", "", "LE MONDE DES OMBRES", "", "I", "", *PAGE],
                         ["II", "", *PAGE]])
    book = roman_book!
    Roman::Pipeline.process!(book: book, pdf_path: pdf)
    corpus = book.active_graph_version.corpus_version
    part = corpus.chapters.parts.sole

    get book_graph_path(book)
    assert_response :success
    assert_select ".book-strip__bar.is-part[data-position='#{part.position}'][aria-label='Partie : #{part.title}']", 1

    timeline = Roman::GraphExplorer.new(book.active_graph_version, user: @user).timeline[:chapters]
    scale = timeline.reject { |chapter| chapter[:part] || chapter[:preamble] }.pluck(:mentions).max.to_i
    timeline.each do |chapter|
      next if chapter[:preamble]

      bar = css_select(".book-strip__bar[data-position='#{chapter[:position]}']").sole
      if chapter[:part]
        assert bar.at_css(".presence__separator"), "une partie est dessinée comme un séparateur"
      else
        meter = bar.at_css(".book-strip__meter")
        expected = chapter[:mentions].zero? ? 2 : 4 + (26 * chapter[:mentions] / [scale, 1].max)
        ratio = (100.0 * chapter[:mentions] / [scale, 1].max).round(1)
        assert_equal "height: #{expected}px", meter["style"]
        assert_equal "--chapter-ratio: #{ratio}%", bar["style"]
      end
    end

    get book_story_path(book, from: part.position, to: part.position)
    assert_response :success
    assert_select ".story-card__eyebrow", "La partie"
    assert_select ".story-card .source-title", "PREMIERE PARTIE — LE MONDE DES OMBRES"
    assert_select ".story-card .story-prose", /Résumé/

    explorer = Roman::GraphExplorer.new(book.active_graph_version, user: @user,
                                        params: { chapter_from: part.position, chapter_to: part.position })
    assert explorer.overview[:nodes].any?, "la sélection d'une partie couvre les entités de ses chapitres"
  ensure
    File.delete(pdf) if pdf && File.exist?(pdf)
  end
end
