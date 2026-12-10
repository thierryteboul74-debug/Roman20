# Suppression définitive d'un livre (admin) : le livre quitte le Catalogue et TOUT ce qui en dépend est
# effacé de la base, pour tous les lecteurs. À ne pas confondre avec « retirer de ma bibliothèque », qui ne
# supprime que le lien users_books d'un lecteur.
#
# Usage typique : un livre dont le traitement est clairement raté (découpage structurel faux, etc.), que
# l'on veut réimporter proprement. Une fois supprimé, le même PDF peut être réimporté.
#
# Les gardes d'immutabilité PostgreSQL interdisent ces suppressions ; elles les acceptent seulement dans la
# transaction qui active `roman.allow_book_purge` (migration AllowControlledBookPurge).
#
# Budget IA : le compteur `ai_budgets.spent_usd` n'est pas modifié (l'argent a été dépensé). Les écritures
# de dépense du pipeline disparaissent avec leurs runs : le montant retiré est noté dans `ai_budgets.notes`
# pour expliquer l'écart du rapprochement (AiBudget#reconciliation). Les dépenses des conversations, sans
# clé étrangère vers le livre, sont conservées.
module Roman
  class BookPurge
    # Un run « running » sans activité depuis ce délai est considéré comme interrompu (dyno redémarré…).
    ACTIVITY_WINDOW = 15.minutes
    IN_PROGRESS_CORPUS = %w[importing chunking embedding].freeze

    class Refused < StandardError; end

    def self.call(book) = new(book).call

    def initialize(book)
      @book = book
    end

    attr_reader :book

    # Ce qui sera supprimé, pour la page de confirmation.
    def inventory
      {
        readers: book.users_books.count,
        chats: book.chats.count,
        messages: Message.where(chat_id: book.chats.select(:id)).count,
        explorations: ExplorationEvent.where(book_id: book.id).count,
        corpus_versions: corpus_versions.count,
        chunks: Chunk.where(corpus_version_id: corpus_version_ids).count,
        graph_versions: graph_versions.count,
        entities: Entity.where(graph_version_id: graph_version_ids).count,
        character_profiles: CharacterProfile.where(graph_version_id: graph_version_ids).count,
        narrative_events: NarrativeEvent.where(narrative_backbone_id: narrative_backbone_ids).count,
        pipeline_runs: pipeline_runs.count,
        llm_calls: llm_calls.count,
        pipeline_cost_usd: pipeline_spend_entries.where(status: "settled").sum(:actual_usd)
      }
    end

    # Raison du refus, ou nil si la suppression est possible.
    def refusal_reason
      return unless processing?

      "Un traitement est en cours sur ce livre : attends sa fin (ou son interruption) avant de le supprimer."
    end

    def call
      reason = refusal_reason
      raise Refused, reason if reason

      title = book.title
      ActiveRecord::Base.transaction do
        connection.execute("SET LOCAL roman.allow_book_purge = 'on'")
        note_purged_spend!(title)
        delete_dependents!
        book.reload.destroy! # users_books, genres ; la couverture est purgée après le commit
        connection.execute("SET LOCAL roman.allow_book_purge = 'off'")
      end
      Rails.logger.info("[Roman::BookPurge] livre ##{book.id} « #{title} » supprimé définitivement")
      book
    end

    private

    def connection = ActiveRecord::Base.connection

    def corpus_versions = CorpusVersion.where(book_id: book.id)
    def corpus_version_ids = corpus_versions.select(:id)
    def graph_versions = GraphVersion.where(book_id: book.id)
    def graph_version_ids = graph_versions.select(:id)
    def narrative_backbone_ids = NarrativeBackbone.where(book_id: book.id).select(:id)
    def pipeline_runs = PipelineRun.where(book_id: book.id)
    def llm_calls = LlmCall.where(pipeline_run_id: pipeline_runs.select(:id))

    def pipeline_spend_entries
      AiSpendEntry.where(pipeline_run_id: pipeline_runs.select(:id))
                  .or(AiSpendEntry.where(llm_call_id: llm_calls.select(:id)))
    end

    def processing?
      recent = ACTIVITY_WINDOW.ago
      return true if corpus_versions.where(status: IN_PROGRESS_CORPUS).where(updated_at: recent..).exists?

      pipeline_runs.where(status: "running").any? do |run|
        [run.updated_at, run.llm_calls.maximum(:created_at)].compact.max > recent
      end
    end

    # Ordre imposé par les clés étrangères : des feuilles vers le livre.
    def delete_dependents!
      ExplorationEvent.where(book_id: book.id).delete_all
      AnswerRecord.where(book_id: book.id).delete_all # leurs usages partent en cascade
      book.chats.destroy_all # messages, sources, artefacts

      # Narrative Backbone : il référence le graphe (entités), le corpus (chapitres, chunks), ses runs et ses appels LLM.
      [NarrativeBranchPoint, NarrativeEvidence, NarrativeParticipant, NarrativeEvent].each do |model|
        model.where(narrative_backbone_id: narrative_backbone_ids).delete_all
      end
      CharacterProfile.where(graph_version_id: graph_version_ids).delete_all
      NarrativeBackbone.where(book_id: book.id).delete_all

      [RelationEvidence, EntityMention, EntityAlias, Relation, Entity, ChunkExtraction].each do |model|
        model.where(graph_version_id: graph_version_ids).delete_all
      end
      CorpusSummary.where(corpus_version_id: corpus_version_ids).delete_all
      Chunk.where(corpus_version_id: corpus_version_ids).delete_all
      Chapter.where(corpus_version_id: corpus_version_ids).delete_all

      spend_ids = pipeline_spend_entries.ids
      AiSpendEntry.where(adjusts_entry_id: spend_ids).or(AiSpendEntry.where(id: spend_ids)).delete_all
      llm_calls.delete_all
      graph_versions.delete_all
      # corpus_versions et pipeline_runs se référencent mutuellement : une seule instruction SQL,
      # les clés étrangères sont vérifiées à sa fin.
      connection.execute(ActiveRecord::Base.sanitize_sql_array([<<~SQL.squish, { book_id: book.id }]))
        WITH runs AS (DELETE FROM pipeline_runs WHERE book_id = :book_id RETURNING id)
        DELETE FROM corpus_versions WHERE book_id = :book_id
      SQL
    end

    def note_purged_spend!(title)
      pipeline_spend_entries.group(:ai_budget_id).pluck(
        :ai_budget_id,
        Arel.sql("SUM(CASE WHEN status = 'settled' THEN actual_usd " \
                 "WHEN status = 'unknown' THEN reserved_usd ELSE 0 END)"),
        Arel.sql("SUM(CASE WHEN status = 'reserved' THEN reserved_usd ELSE 0 END)")
      ).each do |budget_id, spent, reserved|
        budget = AiBudget.find(budget_id)
        next if budget.status == "closed" # budget clôturé : non modifiable (garde en base)

        line = "#{Date.current.iso8601} : suppression du livre « #{title} » (##{book.id}) — " \
               "#{format('%.6f', spent)} $ dépensés et #{format('%.6f', reserved)} $ réservés " \
               "retirés des écritures ; compteurs inchangés."
        budget.update!(notes: [budget.notes.presence, line].compact.join("\n"))
      end
    end
  end
end
