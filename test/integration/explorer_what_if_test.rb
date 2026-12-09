require "test_helper"

# What If dans le chat (décision du 9 décembre 2026) : menu « Et si… ? » masqué ; dans l'Explorer, l'onglet « Et si… ? »
# a les mêmes boutons que « Qui vous répond ? » et le même anti-spoiler ; les suggestions s'ouvrent par l'ampoule,
# comme dans le Chat ; les 3 points de départ viennent du Narrative Backbone (événement ou personnalité) ; le conteur
# reçoit le moment du roman et ses suites, et développe librement la branche qu'il choisit. Faux client IA.
class ExplorerWhatIfTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    Roman::Narrative::Builder.call(@book.active_graph_version, layers: %w[profiles events branches])
    @user = User.create!(email: "ewi-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @user.books << @book
    sign_in @user
    @points = @book.reload.active_narrative_backbone.narrative_branch_points.order(:rank).to_a
  end

  def alternative(type = "evenement")
    Chat.create!(book: @book, user: @user, title: Chat::DEFAULT_TITLE, mode: "alternative", alteration_type: type,
                 suggestions_enabled: true)
  end

  test "un événement : 3 embranchements du backbone, dans l'ordre de l'histoire, ancrés sur leur moment" do
    assert @points.size >= 3, "le livre de test fournit au moins trois embranchements"
    chat = alternative
    Roman::WhatIf::Starters.assign(chat)
    branches = chat.setup["starter_branches"]

    assert_equal 3, branches.size
    assert_equal chat.setup["starters"], branches.map { |b| b["question"] }
    assert(branches.all? { |b| @points.map(&:question).include?(b["question"]) })
    ranks = branches.map { |b| @points.find { |p| p.question == b["question"] }.rank }
    assert_equal ranks.sort, ranks, "ordre de l'histoire"
    assert(branches.all? { |b| b["event_key"].present? })
  end

  test "un événement : l'anti-spoiler écarte les embranchements au-delà du marque-page" do
    UsersBook.where(user: @user, book: @book).update_all(reading_limit_chapter: @points.last.narrative_event.chapter.position - 1)
    chat = alternative
    starters = Roman::WhatIf::Starters.new(chat).call
    assert(starters.none? { |b| b["question"] == @points.last.question })

    chat.update!(setup: { "spoiler_guard" => false })
    assert_equal [], Roman::WhatIf::Starters.new(chat).call.map { |b| b["question"] } - @points.map(&:question)
  end

  test "une personnalité : une question par personnage du backbone, contrôlée ; sinon les points de départ d'avant" do
    chat = alternative("personnalite")
    profiles = @book.active_narrative_backbone.character_profiles.to_a
    assert profiles.size.between?(1, 2), "petit livre de test : un personnage revient, avec un autre trait"

    starters = Roman::WhatIf::Starters.new(chat)
    starters.define_singleton_method(:ask) do |prompt|
      names = prompt.lines.filter_map { |line| line[/\A(\d+) \| ([^|]+) \|/, 2]&.strip }
      { "questions" => names.each_with_index.map { |name, i| { "id" => i + 1, "question" => "Et si #{name} était prudent #{i}" } } +
                       [{ "id" => 9, "question" => "Et si personne ?" }, { "id" => 1, "question" => "Pas une question" }] }
    end
    branches = starters.call
    assert_equal 3, branches.size
    assert(branches.all? { |b| b["question"].match?(/\AEt si .+ prudent \d \?\z/) }, "forme « Et si … ? » imposée")
    assert_equal profiles.map(&:entity_id).sort, branches.map { |b| b["entity_id"] }.uniq.sort, "numéros inconnus écartés"

    # Sans backbone : les points de départ de QuestionSuggester (ici indisponibles), sans ancrage
    other = alternative("personnalite")
    other.book.define_singleton_method(:active_narrative_backbone) { nil }
    Roman::WhatIf::Starters.assign(other)
    assert_equal [], other.setup["starter_branches"]
  end

  test "le conteur : point de départ fixé au premier message, citation du roman, suites du roman, choix libre" do
    chat = alternative
    Roman::WhatIf::Starters.assign(chat)
    chat.save!
    starter = chat.setup["starter_branches"].first
    question = chat.messages.create!(role: "user", content: starter["question"])

    brief = Roman::WhatIf::Brief.anchor!(chat, question)
    assert_equal starter.slice("question", "event_key"), chat.reload.setup["branch"]
    text = brief.instructions(first: true)
    node = Roman::WhatIf::Arc.new(@book).find(starter["event_key"])
    assert_includes text, node.title
    assert_includes text, "Choisis librement"
    assert_no_match(/hypoth/i, text)
    assert_match(/\A> \*\*Dans le roman\*\* \(.+\) : « .+ »\n\n\z/, brief.canon_prefix) if Roman::WhatIf::Arc.new(@book).quotes(node).any?

    # Les messages suivants gardent la branche (l'état de la branche, pas seulement le premier message)
    chat.messages.create!(role: "assistant", content: "### Chapitre 1 — Autrement")
    later = chat.messages.create!(role: "user", content: "Et ensuite ?")
    again = Roman::WhatIf::Brief.anchor!(chat, later)
    assert_equal starter["event_key"], chat.reload.setup["branch"]["event_key"]
    assert_includes again.instructions(first: false), "Poursuis la branche"

    # Idée libre : les grands moments du roman, et le conteur choisit
    free = alternative
    idea = free.messages.create!(role: "user", content: "Et si Passepartout restait à Londres ?")
    brief = Roman::WhatIf::Brief.anchor!(free, idea)
    assert free.reload.setup["branch"]["free"]
    assert_includes brief.instructions(first: true), "Grands moments du roman"
    assert_equal "", brief.canon_prefix
  end

  test "Explorer : onglet « Et si… ? » avec les boutons de la persona, l'anti-spoiler et l'ampoule" do
    get book_graph_path(@book, what_if: 1)
    assert_response :success
    chat = @user.chats.alternatives.sole
    assert_equal "evenement", chat.alteration_type
    assert_equal 3, chat.setup["starters"].size

    assert_select ".explorer-chat__tab.is-active[data-explorer-tab=whatif]"
    assert_select ".explorer-chat__perspective .persona-title", "Qu'est-ce qui change ?"
    assert_select ".explorer-chat__perspective .persona-switch .persona-switch__option", 2
    assert_select ".explorer-chat__perspective .persona-switch__option.is-active", text: /Un événement/
    assert_select ".explorer-chat__perspective .spoiler-guard .fa-bookmark"
    assert_select ".whatif-switch", 0
    # Suggestions derrière l'ampoule (volet fermé), comme dans le Chat
    assert_select ".explorer-chat__composer.chat-composer .chat-composer__suggestions details.chat-suggest__box:not([open]) .chat-suggest__bulb"
    assert_select ".explorer-chat__composer[data-controller*=chat-slider]", 0
    chat.setup["starters"].each { |q| assert_select ".chat-suggest__question span", q }
    # L'onglet « Discuter » ramène la conversation classique
    discussion = @user.chats.discussions.where(book: @book).sole
    assert_select "a.explorer-chat__tab[href=?]", book_chat_path(@book, discussion)

    # Onglet « Discuter » : l'ampoule aussi
    get book_graph_path(@book)
    assert_select ".explorer-chat__composer.chat-composer .chat-suggest__toggle, .explorer-chat__composer.chat-composer #suggestions"
  end

  test "histoire vide créée avant le backbone : ses anciens points de départ sont remplacés à la réouverture" do
    old = alternative
    old.update!(setup: { "starters" => ["Et si une idée ancienne ?"] })
    post book_chats_path(@book), params: { mode: "alternative", alteration_type: "evenement" }
    assert_redirected_to book_chat_path(@book, old)
    assert_equal 3, old.reload.setup["starter_branches"].size
    assert_not_includes old.setup["starters"], "Et si une idée ancienne ?"
  end

  test "anti-spoiler changé avant le premier message : de nouveaux points de départ, dans le même flux" do
    chat = alternative
    Roman::WhatIf::Starters.assign(chat)
    chat.save!
    patch spoiler_guard_chat_path(chat), params: { enabled: "0" }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_includes response.body, 'target="chat_perspective"'
    assert_includes response.body, 'target="suggestions"'
    assert_equal false, chat.reload.setup["spoiler_guard"]
    assert_equal 3, chat.setup["starters"].size
  end
end
