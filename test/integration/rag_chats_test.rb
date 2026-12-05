require "test_helper"

# Chat RAG en Rails : question, attente, réponse avec citations, suivi, avis, échecs.
class Roman::RagChatsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    @book = roman_book!
    @user = User.create!(email: "rag-#{SecureRandom.hex(3)}@example.com", password: "password123")
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    sign_in @user
  end

  def ask_new(question, **extra)
    perform_enqueued_jobs { post book_rag_chats_path(@book), params: { question: question, **extra } }
    @user.chats.rag.order(:id).last
  end

  # Remplace le générateur de réponses le temps du bloc.
  def with_responder(responder)
    Roman::Ai.chat_responder = responder
    yield
  ensure
    Roman::Ai.chat_responder = FAKE_CHAT_RESPONDER
  end

  def answering(text)
    lambda do |chat, _instructions, question|
      chat.messages.create!(role: "user", content: question)
      [chat.messages.create!(role: "assistant", content: text), { input: 10, output: 10 }]
    end
  end

  test "question : attente, puis réponse dont les citations ouvrent le tiroir des sources" do
    post book_rag_chats_path(@book), params: { question: "Qui est Passepartout ?" }
    chat = @user.chats.rag.sole
    assert_redirected_to book_rag_chat_path(@book, chat)
    follow_redirect!
    assert_select "turbo-frame#rag_pending[data-controller=frame-refresh]"
    assert_select "textarea[disabled]"
    get pending_book_rag_chat_path(@book, chat)
    assert_select "[data-progress-finished]", 0

    assert_difference -> { ExplorationEvent.where(user: @user, kind: "question_asked").count }, 1 do
      perform_enqueued_jobs
    end
    get pending_book_rag_chat_path(@book, chat)
    assert_select "turbo-frame#rag_pending [data-progress-finished]"
    get book_rag_chat_path(@book, chat)
    assert_select "turbo-frame#rag_pending", 0
    passage = AnswerRecord.last.payload["passages"].first
    assert_select ".rag-turn__answer a.citation--S[data-turbo-frame=source_drawer][href=?]",
                  book_passage_path(@book, passage["chunk_id"]), text: "S1"
  end

  test "chaque type de citation mène à sa source ; un libellé inconnu n'est pas un lien ; le HTML est échappé" do
    question = "Quelle est la relation entre Phileas Fogg et Passepartout, dans l'ordre du récit ?"
    chat = with_responder(answering("<script>x</script> [S1, R] [C1] [M1] [F1] [T] [I] [S99]")) { ask_new(question) }
    turn = RagTurn.for(chat).sole
    get book_rag_chat_path(@book, chat)
    assert_select ".rag-turn__answer script", 0
    assert_select ".rag-turn__answer span.citation--missing", text: "S99"
    links = css_select("a.citation").map { |a| a["href"] }.uniq
    assert_includes links, book_fact_path(@book, turn.facts.first["relation_id"])
    assert_includes links, timeline_book_rag_answer_path(@book, turn.answer) if turn.timeline.any?
    links.each do |href|
      get href
      assert_response :success, href
      assert_select "turbo-frame#source_drawer .source-title"
    end
  end

  test "un fait mène à sa citation surlignée dans le passage" do
    evidence = RelationEvidence.where(graph_version: @book.active_graph_version).first
    get book_fact_path(@book, evidence.relation)
    href = book_passage_path(@book, evidence.chunk, evidence: evidence.id)
    assert_select "a[href=?]", href
    get href
    assert_select ".source-text mark", text: evidence.quote
    assert_equal evidence.chunk.content, css_select(".source-text").text
  end

  test "même question dans une nouvelle conversation : réponse conservée ; Régénérer recalcule" do
    ask_new("Qui est Passepartout ?")
    reused = ask_new("qui est passepartout")
    assert RagTurn.for(reused).sole.use.reused?
    get book_rag_chat_path(@book, reused)
    assert_select ".chip", text: "Réponse conservée"
    assert_not RagTurn.for(ask_new("qui est passepartout", fresh: "1")).sole.use.reused?
  end

  test "question de suivi : même conversation, échange le plus récent en premier" do
    chat = ask_new("Qui est Passepartout ?")
    perform_enqueued_jobs { post ask_book_rag_chat_path(@book, chat), params: { question: "Et Fix ?" } }
    get book_rag_chat_path(@book, chat)
    assert_equal ["Et Fix ?", "Qui est Passepartout ?"], css_select(".rag-turn__question").map(&:text)
  end

  test "double envoi : une seule réponse calculée ; question vide refusée" do
    post book_rag_chats_path(@book), params: { question: "Qui est Fix ?" }
    chat = @user.chats.rag.sole
    assert_no_enqueued_jobs(only: RagAnswerJob) do
      post ask_book_rag_chat_path(@book, chat), params: { question: "Qui est Fix ?" }
      post book_rag_chats_path(@book), params: { question: "  " }
    end
    assert_equal 1, @user.chats.rag.count
  end

  test "échec : message sans détail technique, question reprise dans le champ, nouvel essai possible" do
    chat = with_responder(->(*) { raise "clé secrète" }) { ask_new("Qui est Fix ?") }
    get book_rag_chat_path(@book, chat)
    assert_select "[role=alert]", /n'a pas pu être calculée/
    assert_no_match "clé secrète", response.body
    assert_select "textarea:not([disabled])", text: "Qui est Fix ?"
    perform_enqueued_jobs { post ask_book_rag_chat_path(@book, chat), params: { question: "Qui est Fix ?" } }
    assert_nil chat.reload.failed_question
    assert_equal 1, RagTurn.for(chat).size
  end

  test "budget atteint : message clair" do
    chat = with_responder(->(*) { raise AiBudget::Exceeded, "plafond" }) { ask_new("Qui est Fix ?") }
    assert_match "budget IA est atteint", chat.failed_question["message"]
  end

  test "traitement interrompu : la saisie est rendue après le délai, et l'ancien job ne calcule plus rien" do
    post book_rag_chats_path(@book), params: { question: "Qui est Fix ?" }
    chat = @user.chats.rag.sole
    travel RagConversation::PENDING_TIMEOUT + 1.second do
      get book_rag_chat_path(@book, chat)
      assert_select "[role=alert]", /interrompue/
      assert_select "textarea:not([disabled])"
      assert_no_difference(-> { Message.count }) { perform_enqueued_jobs }
    end
  end

  test "avis : 👎 retire la réponse du partage, recliquer retire l'avis" do
    use = RagTurn.for(ask_new("Qui est Passepartout ?")).sole.use
    patch feedback_book_rag_answer_path(@book, use.message_id), params: { value: "down" }
    assert_select "turbo-frame button.is-active[aria-label='Mauvaise réponse']"
    assert use.answer_record.reload.revoked?
    patch feedback_book_rag_answer_path(@book, use.message_id), params: { value: "none" }
    assert_nil use.reload.feedback
  end

  test "la conversation d'un autre lecteur est introuvable" do
    chat = ask_new("Qui est Passepartout ?")
    sign_in User.create!(email: "intrus-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get book_rag_chat_path(@book, chat)
    assert_response :not_found
  end

  test "l'avis sur la réponse d'un autre lecteur est refusé" do
    use = RagTurn.for(ask_new("Qui est Passepartout ?")).sole.use
    sign_in User.create!(email: "intrus-#{SecureRandom.hex(3)}@example.com", password: "password123")
    patch feedback_book_rag_answer_path(@book, use.message_id), params: { value: "down" }
    assert_response :not_found
  end

  test "les deux chats restent séparés" do
    chat = ask_new("Qui est Passepartout ?")
    classic = @user.chats.create!(book: @book, title: "Conversation classique")
    classic.messages.create!(role: "user", content: "Bonjour")
    get book_chats_path(@book)
    assert_select ".conversation-list__item", 1
    assert_select ".conversation-list__item", /Conversation classique/
    get book_rag_chats_path(@book)
    assert_select ".conversation-list__item", 1
    assert_select ".conversation-list__item[href=?]", book_rag_chat_path(@book, chat)
  end

  test "exemples : les 15 questions de la campagne d'évaluation pour SON livre, aucune pour un autre" do
    @book.update!(title: "Le Tour du monde en quatre-vingts jours")
    assert_equal 15, Roman::EvaluationCampaign.for(@book)["questions"].size
    @book.update!(title: "Alice au pays des merveilles")
    assert_nil Roman::EvaluationCampaign.for(@book)
  end
end
