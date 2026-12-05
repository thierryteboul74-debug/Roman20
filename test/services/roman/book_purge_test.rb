require "test_helper"

# Suppression définitive d'un livre traité : tout est effacé, malgré les gardes d'immutabilité,
# et uniquement par Roman::BookPurge.
class Roman::BookPurgeTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @user = User.create!(email: "purge-#{SecureRandom.hex(3)}@example.com", password: "password123")
    UsersBook.create!(user: @user, book: @book)
    @chat = Chat.create!(book: @book, user: @user, title: "Questions")
    Roman::Rag::Answerer.new(@chat).call("Qui est Passepartout ?")
    @other_graph, = finalized_graph! # un autre livre, qui ne doit pas être touché
  end

  test "un livre traité (corpus scellé, graphe actif, runs, dépenses, conversation) est entièrement supprimé" do
    corpus_ids = @book.corpus_versions.ids
    graph_ids = @book.graph_versions.ids
    run_ids = PipelineRun.where(book_id: @book.id).ids
    assert CorpusVersion.where(id: corpus_ids, status: "sealed").exists?
    assert CorpusSummary.where(corpus_version_id: corpus_ids).exists?, "le pilote produit des résumés"
    assert AiSpendEntry.where(pipeline_run_id: run_ids).exists?
    inventory = Roman::BookPurge.new(@book).inventory
    assert_equal 1, inventory[:readers]
    assert_equal 1, inventory[:chats]
    assert inventory[:llm_calls].positive?

    Roman::BookPurge.call(@book)

    assert_not Book.exists?(@book.id)
    assert_empty CorpusVersion.where(id: corpus_ids)
    assert_empty Chunk.where(corpus_version_id: corpus_ids)
    assert_empty Chapter.where(corpus_version_id: corpus_ids)
    assert_empty CorpusSummary.where(corpus_version_id: corpus_ids)
    assert_empty GraphVersion.where(id: graph_ids)
    assert_empty Entity.where(graph_version_id: graph_ids)
    assert_empty PipelineRun.where(id: run_ids)
    assert_empty LlmCall.where(pipeline_run_id: run_ids)
    assert_empty AiSpendEntry.where(pipeline_run_id: run_ids)
    assert_empty Chat.where(id: @chat.id)
    assert_empty UsersBook.where(book_id: @book.id)
    assert User.exists?(@user.id), "le lecteur n'est pas supprimé"
    assert GraphVersion.exists?(@other_graph.id), "les autres livres ne sont pas touchés"
  end

  test "le budget garde son compteur et note le montant retiré des écritures" do
    budget = AiSpendEntry.where(pipeline_run_id: PipelineRun.where(book_id: @book.id).select(:id)).first.ai_budget
    spent_before = budget.reload.spent_usd

    Roman::BookPurge.call(@book)

    budget.reload
    assert_equal spent_before, budget.spent_usd
    assert_match "suppression du livre « #{@book.title} »", budget.notes
  end

  test "les gardes restent actives hors de la purge, y compris après une purge" do
    corpus = CorpusVersion.find_by!(book_id: @other_graph.book_id)
    assert_db_rejects(/suppression interdite/) { corpus.delete }
    assert_db_rejects(/suppression de graph_version/) { @other_graph.delete }

    Roman::BookPurge.call(@book)

    assert_db_rejects(/suppression interdite/) { corpus.delete }
    assert_db_rejects(/suppression du pipeline_run/) { PipelineRun.find_by!(book_id: @other_graph.book_id).delete }
    assert_not @other_graph.book.destroy, "la suppression ordinaire d'un livre traité reste refusée"
  end

  test "refus si un import est en cours, accepté si l'import est inactif depuis longtemps" do
    importing = CorpusVersion.start_ingestion!(book: @book, source_filename: "bis.pdf",
                                               source_sha256: SecureRandom.hex(32))
    assert_raises(Roman::BookPurge::Refused) { Roman::BookPurge.call(@book) }
    assert Book.exists?(@book.id)

    importing.update_columns(updated_at: 1.hour.ago)
    importing.ingestion_run&.update_columns(updated_at: 1.hour.ago) # son run « running », abandonné
    Roman::BookPurge.call(@book)
    assert_not Book.exists?(@book.id)
    assert_not CorpusVersion.exists?(importing.id)
  end
end
