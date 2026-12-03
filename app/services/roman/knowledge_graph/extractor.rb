# Étape 4 : extraction des entités et relations, UN appel par micro-chunk (gpt-4o-mini, voir config/roman_ai.yml).
# Reprise : seules les extractions pending / failed sont traitées. Plusieurs appels simultanés
# (concurrency), chacun avec sa connexion. `limit` permet un essai partiel (ex. 3 chunks).
module Roman
  module KnowledgeGraph
    class Extractor
      MAX_ATTEMPTS = 3
      # Erreurs de COMPTE (clé invalide, crédit épuisé, accès refusé) : elles ne viennent pas du chunk.
      # Elles arrêtent toute l'extraction sans consommer de tentative.
      ACCOUNT_ERRORS = /UnauthorizedError|PaymentRequiredError|ForbiddenError/
      class AccountError < StandardError; end

      def self.call(graph, limit: nil, gateway: Roman::Ai::Gateway.new)
        new(graph, gateway).call(limit: limit)
      end

      def initialize(graph, gateway)
        @graph = graph
        @gateway = gateway
        @predicates = Predicate.active.order(:code).to_a
      end

      # Crée les extractions manquantes, traite celles en attente. Retourne le nombre restant à traiter.
      def call(limit: nil)
        ensure_extractions!
        # Reprise après interruption : une extraction restée « processing » est remise en attente.
        @graph.chunk_extractions.where(status: "processing").update_all(status: "pending", updated_at: Time.current)
        # Un chunk en échec 3 fois est ignoré (skipped, motif conservé) pour ne pas bloquer la finalisation.
        @graph.chunk_extractions.where(status: "failed", attempts: MAX_ATTEMPTS..)
              .update_all(status: "skipped", updated_at: Time.current)
        todo = @graph.chunk_extractions.where(status: %w[pending failed]).order(:chunk_id).limit(limit).pluck(:id)
        queue = Queue.new
        todo.each { |id| queue << id }
        workers = [RomanAi.config.kg_extraction.concurrency, todo.size].min
        @budget_error = nil
        Array.new(workers) { Thread.new { work(queue) } }.each(&:join)
        # Budget atteint : TOUS les workers se sont arrêtés proprement avant que l'erreur remonte.
        raise @budget_error if @budget_error

        @graph.chunk_extractions.where(status: %w[pending failed processing]).count
      end

      private

      def ensure_extractions!
        existing = @graph.chunk_extractions.pluck(:chunk_id)
        @graph.corpus_version.chunks.micro.where.not(id: existing).find_each do |chunk|
          ChunkExtraction.create!(graph_version: @graph, chunk: chunk, status: "pending")
        end
      end

      def work(queue)
        ActiveRecord::Base.connection_pool.with_connection do
          until @budget_error
            id = queue.pop(true)
            process(ChunkExtraction.find(id))
          end
        rescue ThreadError
          nil # file vide
        rescue AiBudget::Exceeded, AccountError => e
          @budget_error = e # les autres workers s'arrêtent après leur chunk en cours
        end
      end

      def process(extraction)
        extraction.update!(status: "processing", attempts: extraction.attempts + 1, error_message: nil)
        chunk = extraction.chunk
        settings = RomanAi.config.kg_extraction
        parsed, call = @gateway.complete_json_for_pipeline(
          run: @graph.pipeline_run, purpose: "kg_extraction", model: settings.model,
          system: Prompt.system(@predicates), prompt: Prompt.user(chunk), schema: Prompt.schema,
          max_tokens: settings.max_output_tokens,
          idempotency_key: "pipeline:kg_extraction:gv#{@graph.id}:chunk#{chunk.id}:try#{extraction.attempts}"
        )
        result = ExtractionValidator.new(chunk, @predicates.map(&:code)).call(parsed)
        extraction.update!(status: "succeeded", result: result, llm_call_id: call.id, processed_at: Time.current)
      rescue AiBudget::Exceeded
        extraction.update!(status: "pending", attempts: extraction.attempts - 1)
        raise
      rescue StandardError => e
        if e.class.name.match?(ACCOUNT_ERRORS)
          extraction.update!(status: "pending", attempts: extraction.attempts - 1)
          raise AccountError, "#{e.class}: #{e.message}"
        end

        extraction.update!(status: "failed", error_message: "#{e.class}: #{e.message}".truncate(2000),
                           llm_call_id: extraction.llm_call_id)
      end
    end
  end
end
