require "test_helper"

# Étape 5.3 : réponses conservées (answer_records) et cache partagé entre lecteurs (N1, N2, N3).
# Faux client IA : aucun appel payant.
class Roman::AnswerCacheTest < ActiveSupport::TestCase
  QUESTION = "Qui est Passepartout ?".freeze

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @settings = RomanAi.config.answer_cache
    @saved = @settings.to_h.dup
  end

  teardown { @saved.each { |key, value| @settings[key] = value } }

  def new_chat(mode: "discussion")
    user = User.create!(email: "cache-#{SecureRandom.hex(4)}@example.com", password: "password123")
    Chat.create!(book: @book, user: user, title: "Questions", mode: mode)
  end

  def ask(question, chat: new_chat, fresh: false)
    answerer = Roman::Rag::Answerer.new(chat)
    answer = answerer.call(question, fresh: fresh)
    [answer, answerer, chat]
  end

  def purposes(chat) = AiSpendEntry.where(chat_id: chat.id).pluck(:purpose).sort

  test "réponse calculée : trace complète conservée (contexte, sources, coût, durée)" do
    answer, answerer, chat = ask(QUESTION)
    record = answerer.last_record
    assert record
    assert_nil answerer.last_hit
    assert record.shareable
    assert_equal answer, record.origin_message
    assert_equal answer.content, record.answer
    assert_equal @graph.id, record.graph_version_id
    assert_equal "passepartout", record.question_normalized.split.last
    assert_equal Roman::Rag::Answerer.prompt_sha256, record.answer_prompt_sha256
    assert_equal "identification", record.intent
    assert record.question_embedding.present?
    assert record.payload["passages"].any? && record.payload["entity_order"].any?
    assert_equal MessageSource.where(message_id: answer.id).count, record.sources.size
    assert_equal AiSpendEntry.where(chat_id: chat.id).sum(:actual_usd), record.cost_usd
    assert record.cost_usd.positive?
    assert record.duration_ms.to_i >= 0
    assert_equal "computed", AnswerRecordUse.find_by!(message_id: answer.id).kind
  end

  test "N1 : même question (casse, ponctuation) d'un autre lecteur : réponse resservie sans appel IA" do
    first, first_answerer, = ask(QUESTION)
    answer, answerer, chat = ask("  qui est PASSEPARTOUT  ")
    assert_equal "exact", answerer.last_hit.level
    assert_equal first.content, answer.content
    assert_empty purposes(chat), "aucun embedding ni réponse payés"
    assert_equal %w[user assistant], chat.messages.order(:id).pluck(:role)
    assert_equal MessageSource.where(message_id: first.id).order(:rank).pluck(:source_type, :chunk_id, :relation_id),
                 MessageSource.where(message_id: answer.id).order(:rank).pluck(:source_type, :chunk_id, :relation_id)
    assert_equal 1, first_answerer.last_record.reload.reuse_count
    use = AnswerRecordUse.find_by!(message_id: answer.id)
    assert use.reused?
    assert_equal "exact", use.match_level
    assert_equal first_answerer.last_record.payload.except("entity_order"), answerer.last_payload
  end

  test "N2 + N3 : reformulation proche, contrôle IA favorable : réutilisée (embedding et contrôle seulement)" do
    first, = ask(QUESTION)
    answer, answerer, chat = ask("Qui est donc Passepartout ?")
    hit = answerer.last_hit
    assert_equal "similar", hit.level
    assert hit.verified
    assert_operator hit.similarity, :>=, @settings.candidate_similarity
    assert_equal first.content, answer.content
    assert_equal %w[cache_check query_embedding], purposes(chat)
  end

  test "piège : sujet et objet inversés (mêmes mots) : le contrôle IA refuse, nouvelle réponse calculée" do
    ask("Pourquoi Fix poursuit-il Phileas Fogg ?")
    _, answerer, chat = ask("Pourquoi Phileas Fogg poursuit-il Fix ?")
    assert_nil answerer.last_hit
    assert_includes purposes(chat), "cache_check", "le candidat (mêmes mots) a bien été soumis au contrôle IA"
    assert_includes purposes(chat), "chat_answer"
    assert_equal 2, AnswerRecord.where(graph_version: @graph).count
  end

  test "sans contrôle IA, seuil strict : une reformulation moins proche est recalculée" do
    @settings.verify_with_llm = false
    ask(QUESTION)
    _, answerer, chat = ask("Qui est donc Passepartout ?")
    assert_nil answerer.last_hit
    assert_not_includes purposes(chat), "cache_check"
  end

  test "intention différente (analyse déterministe) : réutilisée seulement si same_intent_and_scope est désactivé (défaut)" do
    @settings.same_intent_and_scope = true
    ask("Qui est Passepartout dans le roman ?")
    _, kept, = ask("Dans le roman, qui est Passepartout ?") # intention « general » au lieu d'« identification »
    assert_nil kept.last_hit
    kept.last_record.update!(revoked_at: Time.current) # on ne garde que la 1re réponse comme candidate
    @settings.same_intent_and_scope = false
    _, relaxed, chat = ask("Dans le roman, qui est Passepartout ?")
    assert_equal "similar", relaxed.last_hit&.level
    assert_includes purposes(chat), "cache_check"
  end

  test "question de suivi, mode « Et si… », Régénérer : jamais servis depuis le cache" do
    ask(QUESTION)
    chat = new_chat
    ask("Qui est Phileas Fogg ?", chat: chat)
    _, follow_up, = ask(QUESTION, chat: chat)
    assert_nil follow_up.last_hit
    assert_not follow_up.last_record.shareable, "une question de suivi n'est pas partagée"

    _, creative, = ask(QUESTION, chat: new_chat(mode: "alternative"))
    assert_nil creative.last_hit
    assert_not creative.last_record.shareable

    _, regenerated, = ask(QUESTION, fresh: true)
    assert_nil regenerated.last_hit
    assert regenerated.last_record.shareable
  end

  test "réponse jugée mauvaise (👎) : retirée du partage, la suivante est recalculée" do
    first, answerer, = ask(QUESTION)
    AnswerRecordUse.find_by!(message_id: first.id).give_feedback!(-1)
    assert answerer.last_record.reload.revoked?
    _, again, = ask(QUESTION)
    assert_nil again.last_hit
  end

  test "autre empreinte de prompt ou cache désactivé : pas de réutilisation" do
    ask(QUESTION)
    @settings.enabled = false
    _, disabled, = ask(QUESTION)
    assert_nil disabled.last_hit
  end

  test "en base : le contenu d'une réponse conservée est figé ; compteurs et retrait restent modifiables" do
    _, answerer, = ask(QUESTION)
    record = answerer.last_record
    assert_db_rejects(/figé/) { AnswerRecord.where(id: record.id).update_all(answer: "autre réponse") }
    assert_db_rejects(/figé/) { AnswerRecord.where(id: record.id).update_all(graph_version_id: record.graph_version_id + 1) }
    AnswerRecord.where(id: record.id).update_all(reuse_count: 5, revoked_at: Time.current)
    assert_equal 5, record.reload.reuse_count
  end

  test "en base : le journal d'exploration est en insertion seule (suppression permise)" do
    user = new_chat.user
    entity = @graph.entities.first
    event = ExplorationEvent.create!(user: user, book: @book, graph_version: @graph, kind: "entity_opened", entity: entity)
    assert_equal ExplorationEvent.stable_key(entity), event.stable_key
    assert_db_rejects(/insertion seule/) { ExplorationEvent.where(id: event.id).update_all(kind: "entity_expanded") }
    assert_difference(-> { ExplorationEvent.count }, -1) { ExplorationEvent.where(id: event.id).delete_all }
  end
end
