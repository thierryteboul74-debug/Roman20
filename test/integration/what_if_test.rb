require "test_helper"

# What If, première version utilisable : embranchements en mots simples (l'arc n'est jamais montré) -> « Dans le roman »
# -> divergence -> conséquences d'abord -> trois versions -> récit dans la conversation alternative (sauvegardée,
# reprenable). Faux client IA.
class WhatIfTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    Roman::Narrative::Builder.call(@book.active_graph_version, layers: %w[profiles events])
    @user = User.create!(email: "wi-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @user.books << @book
    sign_in @user
    @arc = Roman::WhatIf::Arc.new(@book)
    @node = @arc.nodes.first
  end

  test "des embranchements en mots simples, sans schéma ; un clic montre ce que dit le roman" do
    assert @arc.available?, "le registre du livre de test doit fournir au moins deux moments"
    suggestion = @arc.suggestions.first
    assert suggestion, "au moins un embranchement proposé"
    assert_match(/\AEt si .+ \?\z/, suggestion.question)

    get book_what_if_path(@book)
    assert_response :success
    assert_select ".wi-path, .wi-node", 0, "l'arc narratif n'est pas montré au lecteur"
    assert_select ".wi-suggestion", @arc.suggestions.size
    href = event_book_what_if_path(@book, suggestion.stable_key, question: suggestion.question)
    assert_select "a.wi-suggestion[href=?][data-turbo-frame=what_if_panel]", href
    assert_select "form.wi-idea select[name=event_key] option", @arc.nodes.size
    assert_match "Aucun scénario", response.body

    get href
    assert_response :success
    assert_select "turbo-frame#what_if_panel .wi-tag--canon", "Dans le roman"
    assert_select ".wi-panel__title", suggestion.title
    assert_select "form[action=?] textarea[name=divergence]", scenarios_book_what_if_path(@book), text: suggestion.question
  end

  test "la numérotation repart à chaque partie : le chapitre est précédé de sa partie" do
    siblings = [[1, "IV"], [5, "LIVRE I"], [10, "CHAPITRE CINQ — UNE CONSPIRATION"], [18, "LIVRE II"], [21, "CHAPITRE TROIS — L'ANNEAU"]]
    majors = Roman::Narrative::MajorEvents
    assert_nil majors.part_heading(1, siblings), "avant la première partie : pas de partie"
    assert_equal "Livre I", majors.part_heading(10, siblings)
    assert_equal "Livre II", majors.part_heading(21, siblings)
    assert_equal "Deuxième partie", majors.part_heading(3, [[2, "DEUXIÈME PARTIE"]])
    assert_nil majors.part_heading(3, [[2, "Le livre de Bilbon raconte sa partie de l'aventure"]]), "un titre ordinaire n'est pas une partie"
    assert_equal majors.chapter_label(@node.chapter), @arc.chapter_label(@node), "livre sans parties : libellé inchangé"
  end

  test "embranchements du backbone (couche « branches ») : questions en mots simples, sans moment au-delà du marque-page" do
    Roman::Narrative::Builder.call(@book.reload.active_graph_version, layers: %w[branches])
    arc = Roman::WhatIf::Arc.new(@book, user: @user)
    points = arc.backbone.narrative_branch_points.order(:rank).to_a
    assert points.size >= 3, "le livre de test fournit au moins trois embranchements"
    assert_equal points.map(&:question), arc.suggestions.map(&:question)
    assert(points.each_cons(2).all? { |a, b| a.narrative_event.story_order < b.narrative_event.story_order }, "ordre de l'histoire")
    assert(points.none? { |p| p.question.include?("cle-inventee") }, "clé inconnue écartée")
    assert(arc.suggestions.all? { |s| s.question.match?(/\AEt si .+ \?\z/) })

    get book_what_if_path(@book)
    assert_select ".wi-suggestion__question", points.first.question

    # Marque-page avant le dernier embranchement : il disparaît (et l'on retombe sur les questions génériques s'il
    # en reste moins de trois).
    limit = points.last.narrative_event.chapter.position - 1
    UsersBook.where(user: @user, book: @book).update_all(reading_limit_chapter: limit)
    visible = Roman::WhatIf::Arc.new(@book, user: @user).suggestions
    assert(visible.all? { |s| s.chapter.position <= limit })
    get book_what_if_path(@book)
    assert_select ".wi-suggestion__question", { count: 0, text: points.last.question }
    assert_select "meta[name=turbo-cache-control][content=no-cache]", 1
  end

  test "divergence : conséquences d'abord, puis trois versions, puis le récit de la version choisie" do
    assert_enqueued_with(job: Roman::WhatIfConsequencesJob) do
      post scenarios_book_what_if_path(@book), params: { event_key: @node.stable_key, divergence: "Et si tout s'arrêtait ici ?" }
    end
    chat = @user.chats.alternatives.order(:id).last
    assert_redirected_to scenario_book_what_if_path(@book, chat)

    follow_redirect!
    assert_select ".wi-analysis--pending"
    assert_select "turbo-frame#what_if_analysis[data-controller=frame-refresh]"

    perform_enqueued_jobs(only: Roman::WhatIfConsequencesJob)
    scenario = Roman::WhatIf::Scenario.new(chat.reload)
    assert scenario.ready?
    following = @arc.after(@node).map(&:stable_key)
    assert_equal following.sort, scenario.analysis["consequences"].map { |c| c["key"] }.sort, "aucune clé inventée"
    assert_equal "moyenne", scenario.hypotheses.last["plausibility"], "valeur hors liste ramenée à « moyenne »"

    get scenario_book_what_if_path(@book, chat)
    assert_select ".wi-step", 3
    assert_select ".wi-compare .wi-tag--canon", "Dans le roman"
    assert_select ".wi-effects--modified .wi-effects__item", 1 if following.any?
    assert_select "turbo-frame#what_if_panel .wi-panel__waiting"
    assert_select ".wi-hypothesis", 3
    assert_select "form[action=?]", choose_book_what_if_path(@book, chat, hypothesis: 1)

    assert_enqueued_with(job: ChatResponseJob) { post choose_book_what_if_path(@book, chat, hypothesis: 1) }
    assert_redirected_to scenario_book_what_if_path(@book, chat)
    follow_redirect!
    assert_select "turbo-frame#what_if_panel #messages .message", 2 # la divergence, puis le récit qui s'écrit
    assert_select "turbo-frame#what_if_panel #message_form"
    assert_select ".wi-story__version", text: /Tout s'arrête/
    assert_select ".wi-hypothesis--chosen .wi-hypothesis__chosen"
    assert_select "turbo-frame#what_if_analysis form[action^=?]", choose_book_what_if_path(@book, chat), 0
    assert_match "Version choisie : Tout s'arrête", chat.messages.where(role: "user").sole.content

    # Le conteur reçoit l'état de la branche, pas seulement le premier message
    job = ChatResponseJob.new
    job.instance_variable_set(:@chat, chat.reload)
    job.instance_variable_set(:@book, @book)
    assert_match "Hypothèse choisie : Tout s'arrête", job.send(:branch_context)

    # Reprise : le scénario est dans « Mes scénarios » ; un second choix n'écrit pas un second récit
    assert_no_enqueued_jobs(only: ChatResponseJob) { post choose_book_what_if_path(@book, chat, hypothesis: 0) }
    get book_what_if_path(@book)
    assert_select ".wi-saved__item[href=?]", scenario_book_what_if_path(@book, chat), text: /Et si tout s'arrêtait ici/
  end

  test "divergence vide ou événement inconnu : rien n'est créé" do
    assert_no_difference -> { Chat.count } do
      post scenarios_book_what_if_path(@book), params: { event_key: @node.stable_key, divergence: "court" }
      post scenarios_book_what_if_path(@book), params: { event_key: "inconnu", divergence: "Et si tout changeait ?" }
    end
  end

  test "le scénario d'un autre lecteur reste privé" do
    scenario = Roman::WhatIf::Scenario.start!(user: @user, book: @book, node: @node, divergence: "Et si rien ne changeait ?")
    sign_in User.create!(email: "autre-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get scenario_book_what_if_path(@book, scenario)
    assert_response :not_found
  end

  test "marque-page : aucun moment au-delà du dernier chapitre lu" do
    first_chapter = @node.chapter.position
    UsersBook.where(user: @user, book: @book).update_all(reading_limit_chapter: first_chapter)
    arc = Roman::WhatIf::Arc.new(@book, user: @user)
    assert(arc.nodes.all? { |n| n.chapter.position <= first_chapter })
  end
end
