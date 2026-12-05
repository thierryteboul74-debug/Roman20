require "test_helper"

# Chat des lecteurs (/books/:id/chats) : la réponse passe par Roman::Rag::Answerer
# (recherche hybride, rerank, contexte RAG + graphe de connaissances), sans appel IA réel.
class ChatResponseJobTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @user = new_user
  end

  def new_user = User.create!(email: "chat-#{SecureRandom.hex(4)}@example.com", password: "password123")

  # Titre déjà donné et suggestions désactivées : seuls les appels de la réponse sont exercés.
  def new_chat(book: @book, user: @user)
    Chat.create!(book: book, user: user, title: "Questions", suggestions_enabled: false)
  end

  # Ce que fait MessagesController : la question, puis une réponse vide remplie par le job.
  def ask(chat, question)
    chat.messages.create!(role: "user", content: question)
    assistant = chat.messages.create!(role: "assistant", content: "")
    ChatResponseJob.perform_now(assistant.id)
    assistant.reload
  end

  test "la réponse s'appuie sur le contexte RAG + graphe du livre et remplit le message existant" do
    chat = new_chat
    answer = ask(chat, "Qui est Passepartout ?")

    assert_match "D'après [S1]", answer.content
    assert_equal %w[user assistant], chat.messages.order(:id).pluck(:role), "aucun message en double"
    instructions = FAKE_CHAT_RESPONDER_CALLS.last[:instructions]
    assert_includes instructions, "## Extraits du roman"
    assert_includes instructions, "## Faits du graphe de connaissances"
    assert_includes instructions, "UNIQUEMENT à partir des sources"
    assert_includes instructions, Roman::Rag::Answerer::NO_ANSWER
    assert_includes instructions, @book.title

    sources = MessageSource.where(message_id: answer.id)
    assert sources.where(source_type: "chunk").any?
    assert sources.where(source_type: "relation").any?
    corpus = @book.active_graph_version.corpus_version
    assert Chunk.where(id: sources.where.not(chunk_id: nil).select(:chunk_id)).all? { |c| c.corpus_version_id == corpus.id },
           "seulement des passages du livre de la conversation"
    assert_equal "computed", AnswerRecordUse.find_by!(message_id: answer.id).kind
  end

  test "la question rejoint le journal d'exploration : « Mon exploration » et fiches du graphe" do
    chat = new_chat
    answer = ask(chat, "Qui est Passepartout ?")
    event = ExplorationEvent.find_by!(chat: chat, kind: "question_asked")
    assert_equal [answer.id, "Qui est Passepartout ?"], [event.message_id, event.payload["question"]]
    passepartout = @book.active_graph_version.entities.find_by!(name: "Passepartout")
    assert_includes event.payload["entity_ids"], passepartout.id
  end

  test "question de suivi : l'historique de la conversation est transmis, sans la réponse en cours" do
    chat = new_chat
    first = ask(chat, "Qui est Passepartout ?")
    ask(chat, "Et quel est son lien avec Phileas Fogg ?")

    assert_equal ["Qui est Passepartout ?", first.content], FAKE_CHAT_RESPONDER_CALLS.last[:history]
    assert_equal 4, chat.messages.count
    assert_equal 1, AnswerRecord.where(shareable: true).count, "une question de suivi n'est pas partagée"
  end

  test "même première question d'un autre lecteur : réponse conservée resservie dans le message existant" do
    first = ask(new_chat, "Qui est Passepartout ?")
    calls = FAKE_CHAT_RESPONDER_CALLS.size
    chat = new_chat(user: new_user)
    answer = ask(chat, "qui est PASSEPARTOUT")

    assert_equal first.content, answer.content
    assert_equal calls, FAKE_CHAT_RESPONDER_CALLS.size, "aucune nouvelle génération"
    assert_equal %w[user assistant], chat.messages.order(:id).pluck(:role)
    assert_equal "reused", AnswerRecordUse.find_by!(message_id: answer.id).kind
    assert MessageSource.where(message_id: answer.id).any?
  end

  test "livre sans graphe actif : aucune réponse inventée" do
    chat = new_chat(book: roman_book!)
    answer = ask(chat, "Qui est Passepartout ?")

    assert_equal ChatResponseJob::NOT_READY, answer.content
    assert_empty FAKE_CHAT_RESPONDER_CALLS
    assert_empty MessageSource.where(message_id: answer.id)
  end

  test "erreur technique : message neutre, sans détail interne" do
    install_fake_ai!(fail_on: ->(_) { true })
    Roman::Ai.chat_responder = ->(**) { raise "clé API invalide" }
    answer = ask(new_chat, "Qui est Passepartout ?")

    assert_equal ChatResponseJob::FAILED, answer.content
  end
end
