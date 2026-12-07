require "test_helper"

# Personas du chat (Narrateur, Auteur, Personnage), marque-page anti-spoiler et contrôle qualité du contexte RAG.
class Roman::PerspectiveTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @user = User.create!(email: "persona-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @user.users_books.create!(book: @book)
    @chat = Chat.create!(book: @book, user: @user, title: "Questions")
    @graph = @book.active_graph_version
    @first_chapter = @graph.corpus_version.chapters.order(:position).first
    @passepartout = @graph.entities.find_by!(name: "Passepartout")
    FAKE_CHAT_RESPONDER_CALLS.clear
  end

  def bookmark!(position) = UsersBook.find_by!(user: @user, book: @book).update!(reading_limit_chapter: position)

  def persona!(kind, entity = nil)
    @chat.update!(setup: @chat.setup.merge("persona" => Roman::Rag::Perspective.setup_value(kind, entity)))
  end

  def context_for(question, perspective = Roman::Rag::Perspective.for(@chat))
    retrieval = Roman::Rag::Retriever.new(@graph, chat: @chat, perspective: perspective).call(question)
    ranked = Roman::Rag::Reranker.new(chat: @chat).call(question, retrieval.candidates, intent: retrieval.analysis.intent)
    [Roman::Rag::ContextBuilder.new(retrieval, ranked, perspective: perspective).call, retrieval, ranked]
  end

  # --- Contrôle qualité ---------------------------------------------------------------------------------------

  # Contexte construit à partir d'un classement dont les notes sont imposées (le corpus de test est trop petit
  # pour contenir des passages hors sujet).
  def context_with_scores(question, scores)
    _, retrieval, ranked = context_for(question)
    ranked.zip(scores).each { |unit, (rerank, rrf)| unit.rerank_score = rerank; unit.normalized_rrf = rrf if rrf }
    [Roman::Rag::ContextBuilder.new(retrieval, ranked).call, ranked]
  end

  test "qualité : un passage jugé non pertinent par le reclassement n'entre jamais dans le contexte" do
    context, ranked = context_with_scores("Qui est Passepartout ?", [[0.9], [0.0], [0.29]])
    assert_equal [ranked.first.chunk.id], context.passages.map { |_, unit| unit.chunk.id }
  end

  test "qualité : reclassement indisponible, seuil sur le score RRF normalisé" do
    context, ranked = context_with_scores("Qui est Passepartout ?", [[nil, 1.0], [nil, 0.6], [nil, 0.2]])
    assert_equal ranked.first(2).map { |u| u.chunk.id }.sort, context.passages.map { |_, unit| unit.chunk.id }.sort
  end

  test "qualité : rien d'assez pertinent, aucun passage transmis" do
    context, = context_for("Quelle est la recette du pudding aux cerises ?")
    assert_empty context.passages
  end

  test "qualité : les faits du graphe sous la confiance minimale sont écartés" do
    navigator = Roman::Rag::GraphNavigator.new(@graph, min_fact_confidence: 101)
    assert_empty navigator.facts([@passepartout.id])
    assert Roman::Rag::GraphNavigator.new(@graph).facts([@passepartout.id]).any?
  end

  # --- Personas -----------------------------------------------------------------------------------------------

  test "Narrateur par défaut ; personnage introuvable : retour au Narrateur" do
    assert Roman::Rag::Perspective.for(@chat).narrator?
    @chat.update!(setup: { "persona" => { "kind" => "character", "entity_id" => 0, "entity_key" => "inconnu" } })
    assert Roman::Rag::Perspective.for(@chat).narrator?
    assert_nil Roman::Rag::Perspective.setup_value("character", @graph.entities.where.not(entity_type: "character").first)
    assert_nil Roman::Rag::Perspective.setup_value("assistant")
  end

  test "personnage retrouvé par son nom normalisé (nouvelle version du graphe)" do
    @chat.update!(setup: { "persona" => { "kind" => "character", "entity_id" => 0, "entity_key" => @passepartout.normalized_name } })
    assert_equal @passepartout, Roman::Rag::Perspective.for(@chat).entity
  end

  test "prompt : la persona ouvre les consignes ; réponse étiquetée (messages.persona)" do
    persona!("author")
    answer = Roman::Rag::Answerer.new(@chat).call("Qui est Passepartout ?")
    instructions = FAKE_CHAT_RESPONDER_CALLS.last[:instructions]
    assert_match(/\ATu es .*l'auteur de « #{Regexp.escape(@book.title)} »/, instructions)
    assert_match "Ton rôle est fixé par l'application", instructions
    assert_equal({ "kind" => "author", "label" => "L'auteur" }, answer.reload.persona)

    persona!("character", @passepartout)
    answer = Roman::Rag::Answerer.new(@chat).call("Que fais-tu à Londres ?")
    assert_match(/\ATu es Passepartout, en personne/, FAKE_CHAT_RESPONDER_CALLS.last[:instructions])
    assert_equal "Passepartout", answer.reload.persona["label"]
    assert_equal @passepartout.id, answer.persona["entity_id"]
  end

  test "personnage : ni synopsis ni résumés de chapitres ; ses passages sont favorisés" do
    persona!("character", @passepartout)
    context, retrieval = context_for("Raconte le voyage dans l'ordre, de Londres à Suez.")
    assert_nil context.synopsis
    assert_empty context.summaries
    assert_includes retrieval.active_channels, :persona
    mentioned = EntityMention.where(entity: @passepartout).pluck(:chunk_id)
    macros = Chunk.where(id: Chunk.where(id: mentioned).select(:parent_id)).pluck(:parent_id)
    assert context.macro_summaries.all? { |summary| macros.include?(summary.chunk_id) }
  end

  test "cache : une réponse du Narrateur n'est jamais resservie à un Personnage" do
    narrator = Roman::Rag::Perspective.new
    character = Roman::Rag::Perspective.new(kind: "character", entity: @passepartout)
    refute_equal Roman::Rag::Answerer.prompt_sha256(narrator), Roman::Rag::Answerer.prompt_sha256(character)

    Roman::Rag::Answerer.new(@chat).call("Qui est Passepartout ?")
    other = Chat.create!(book: @book, user: @user, title: "Passepartout",
                         setup: { "persona" => Roman::Rag::Perspective.setup_value("character", @passepartout) })
    answerer = Roman::Rag::Answerer.new(other)
    answerer.call("Qui est Passepartout ?")
    assert_nil answerer.last_hit, "réponse recalculée pour le personnage"
  end

  # --- Marque-page --------------------------------------------------------------------------------------------

  test "marque-page : Narrateur limité aux chapitres lus (passages, résumés, faits), sans synopsis" do
    bookmark!(@first_chapter.position)
    perspective = Roman::Rag::Perspective.for(@chat)
    assert_equal [@first_chapter.id], perspective.allowed_chapter_ids(@graph.corpus_version)

    context, retrieval = context_for("Raconte le voyage de Phileas Fogg dans l'ordre, de Londres à Suez.", perspective)
    assert_nil context.synopsis
    assert context.passages.all? { |chunk, _| chunk.chapter_id == @first_chapter.id }
    assert retrieval.candidates.all? { |unit| unit.chunk.chapter_id == @first_chapter.id }
    assert context.summaries.all? { |summary| summary.chapter_id == @first_chapter.id }
    assert context.macro_summaries.all? { |summary| summary.chunk.chapter_id == @first_chapter.id }
    assert context.facts.flat_map(&:relation_evidences).all? { |e| e.chunk.chapter_id == @first_chapter.id }
    assert retrieval.chapter_ids.all? { |id| id == @first_chapter.id }
  end

  test "marque-page : jamais pour l'Auteur ; anti-spoiler désactivé : tout le livre" do
    bookmark!(@first_chapter.position)
    persona!("author")
    refute Roman::Rag::Perspective.for(@chat).limited?

    persona!("narrator")
    assert Roman::Rag::Perspective.for(@chat).limited?
    @chat.update!(setup: @chat.setup.merge("spoiler_guard" => false))
    refute Roman::Rag::Perspective.for(@chat).limited?
  end

  test "marque-page : la portée de lecture est enregistrée avec la réponse et sépare le cache" do
    bookmark!(@first_chapter.position)
    answer = Roman::Rag::Answerer.new(@chat).call("Qui est Passepartout ?")
    record = AnswerRecord.find_by!(origin_message: answer)
    assert_equal @first_chapter.position, record.reading_limit_chapter
    assert_equal @first_chapter.position, answer.reload.persona["reading_limit_chapter"]
    assert_match "ne révèle rien de ce qui vient après", FAKE_CHAT_RESPONDER_CALLS.last[:instructions]

    # Un lecteur sans marque-page ne reçoit pas cette réponse partielle
    reader = User.create!(email: "lecteur-#{SecureRandom.hex(3)}@example.com", password: "password123")
    answerer = Roman::Rag::Answerer.new(Chat.create!(book: @book, user: reader, title: "Passepartout"))
    answerer.call("Qui est Passepartout ?")
    assert_nil answerer.last_hit
  end

  # --- Questions sur l'œuvre (retour de test : « Quelle était votre intention… » → aucune réponse) ----------

  test "question sur l'œuvre : interprétation de tout le livre (synopsis et résumés de chapitres)" do
    ["Quelle était votre intention en écrivant ce livre ?", "Quels sont les thèmes du roman ?",
     "Pourquoi ce titre ?", "Qu'avez-vous voulu dire avec ce livre ?"].each do |question|
      analysis = Roman::Rag::QueryAnalyzer.call(question)
      assert_equal %i[interpretation global], [analysis.intent, analysis.scope], question
    end
    # Les questions sur un épisode restent locales
    assert_equal :local, Roman::Rag::QueryAnalyzer.call("Qui est Passepartout ?").scope
    assert_equal :local, Roman::Rag::QueryAnalyzer.call("Quel message Fix envoie-t-il à Londres ?").scope
    assert_equal :causality, Roman::Rag::QueryAnalyzer.call("Pourquoi Fogg part-il ?").intent
  end

  test "Auteur : toujours le synopsis, même pour une question locale" do
    persona!("author")
    context, = context_for("Qui est Passepartout ?")
    assert_equal :local, context.profile
    assert context.synopsis
  end

  test "règles : le sens de l'œuvre se traite comme une interprétation, pas comme un manque de sources" do
    assert_match "sens de l'œuvre", Roman::Rag::Answerer::RULES
  end

  # --- Intentions de l'auteur : inférence encadrée ------------------------------------------------------------

  test "reclassement : critère propre aux questions d'interprétation (étayer plutôt que répondre)" do
    assert_match "étayer", Roman::Rag::Reranker::CRITERIA.fetch(:interpretation)
  end

  test "Auteur : intentions déduites du texte, appuyées sur un passage, rien d'extérieur au texte" do
    text = Roman::Rag::Perspective.new(kind: "author").instructions(@book)
    assert_match "appuie chaque interprétation sur un passage cité", text
    assert_match "ni ta biographie, ni ta correspondance, ni ton éditeur", text
    assert_match "le texte seul ne permet pas de le dire", text
    assert_match "Donne d'abord l'interprétation, puis ce qui l'appuie", Roman::Rag::Answerer::RULES
  end

  # --- Voix : l'Auteur et le Personnage parlent au lecteur, à la première personne -----------------------------

  test "voix : Auteur et Personnage en conversation à la première personne, rappel en fin de prompt" do
    persona!("character", @passepartout)
    Roman::Rag::Answerer.new(@chat).call("Que fais-tu à Londres ?")
    instructions = FAKE_CHAT_RESPONDER_CALLS.last[:instructions]
    assert_match "à la première personne", instructions
    assert_match "Tu ne sais pas que tu es un personnage de roman", instructions
    assert_match(/## Ta voix\nRappel : tu ES Passepartout.*\z/m, instructions)
    assert instructions.index("## Ta voix") > instructions.index("## Extraits du roman"), "le rappel suit les sources"
    refute_match "en **gras**", instructions

    persona!("author")
    Roman::Rag::Answerer.new(@chat).call("Pourquoi ce titre ?")
    instructions = FAKE_CHAT_RESPONDER_CALLS.last[:instructions]
    assert_match "Tu dis « je »", instructions
    assert_match "c'est TON livre", instructions
    assert_match(/## Ta voix\nRappel : tu es .* à la première personne/, instructions)
    refute_match "en **gras**", instructions
  end

  test "voix : le Narrateur garde la mise en forme d'exposé ; personne ne parle « des sources »" do
    Roman::Rag::Answerer.new(@chat).call("Qui est Passepartout ?")
    instructions = FAKE_CHAT_RESPONDER_CALLS.last[:instructions]
    assert_match "en **gras**", instructions
    assert_match "le lecteur ne les voit pas", Roman::Rag::Answerer::RULES
    refute_match "on peut y lire", Roman::Rag::Answerer::RULES
  end

  test "consignes des personas versionnées : elles entrent dans l'empreinte du cache" do
    assert_match Roman::Rag::Perspective::PROMPT_VERSION, Roman::Rag::Perspective.new(kind: "author").cache_key
  end

  # --- Sources présentées au lecteur ---------------------------------------------------------------------------

  test "sources lisibles : ordre du contexte transmis au modèle (vue d'ensemble, extraits, faits)" do
    persona!("author") # synopsis toujours transmis
    answer = Roman::Rag::Answerer.new(@chat).call("Qui est Passepartout ?")
    groups = Roman::Rag::ReaderSources.new(answer).call
    assert_equal ["Résumés", "Extraits du livre", "Faits établis"], groups.map(&:title)
    overview = groups.first.items.map(&:kind)
    assert_equal :book, overview.first
    assert_equal overview, overview.sort_by { |kind| %i[book chapter episode].index(kind) }

    instructions = FAKE_CHAT_RESPONDER_CALLS.last[:instructions]
    passages = groups[1].items.map { |item| instructions.index(item.text) }
    assert passages.all?, "chaque extrait affiché a été transmis au modèle"
    assert_equal passages.sort, passages, "même ordre que dans le contexte"
  end

  test "sources lisibles : avec un marque-page, la citation d'un fait est prise avant le marque-page" do
    bookmark!(@first_chapter.position)
    answer = Roman::Rag::Answerer.new(@chat).call("Quel est le lien entre Passepartout et Phileas Fogg ?")
    facts = Roman::Rag::ReaderSources.new(answer).call.find { |group| group.title == "Faits établis" }&.items.to_a
    assert facts.any?
    assert facts.all? { |item| item.location.nil? || item.location.include?(@first_chapter.title) }
  end

  test "nom lisible d'un chapitre, quel que soit le format du livre (pas de « Chapitre DEUXIÈME PARTIE »)" do
    names = ["I", "DEUXIÈME PARTIE.", "PREMIERE PARTIE", "CHAPITRE II............8", "CHAPITRE XXVI", "12", "Début de l'œuvre"]
    assert_equal ["Chapitre I", "Deuxième partie", "Premiere partie", "Chapitre II", "Chapitre XXVI", "Chapitre 12",
                  "Début de l'œuvre"], names.map { |name| Roman::Rag::ReaderSources.chapter_name(name) }
  end
end
