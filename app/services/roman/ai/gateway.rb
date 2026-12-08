# Passerelle UNIQUE des appels IA du pipeline et du chatbot. Pour chaque appel :
#  1. trace la requête (llm_calls, pour le pipeline) ;
#  2. réserve le coût estimé (AiBudget#reserve!) : refus AVANT l'appel si le plafond serait dépassé ;
#  3. appelle l'API ;
#  4. règle la dépense au coût réel (tokens renvoyés) et enregistre la sortie brute.
# Erreur : réservation libérée (refus du fournisseur) ou comptée comme dépensée (timeout : prudence).
# Cache : une requête identique déjà réussie n'est jamais repayée (réponse rejouée depuis llm_calls).
module Roman
  module Ai
    class Gateway
      UNKNOWN_OUTCOME_ERRORS = /Timeout|ConnectionFailed|ServerError|ServiceUnavailable|EOFError|Errno/

      def initialize(budget: AiBudget.current, client: Roman::Ai.client)
        @budget = budget
        @client = client
      end

      # Embeddings de textes du corpus, rattachés à un run d'ingestion. Retourne les vecteurs.
      def embed_for_pipeline(texts, run:, idempotency_key:)
        model = settings.embeddings.model
        call = start_call(run, "embedding", settings.embeddings.provider, model,
                          { count: texts.size, chars: texts.sum(&:length) }, digest(model, *texts))
        entry = reserve(call, run, "embedding", model, estimate_tokens(texts.join), 0, idempotency_key)
        result, ms = timed { @client.embed(texts, model: model, dimensions: settings.embeddings.dimensions) }
        settle(entry, result[:input_tokens], 0)
        call.succeed!(response: nil, input_tokens: result[:input_tokens], output_tokens: 0,
                      cost_usd: entry.reload.actual_usd, duration_ms: ms)
        result[:vectors]
      rescue StandardError => e
        fail_call(call, entry, e)
        raise
      end

      # Embeddings des questions du chatbot (scope conversation, pas de llm_call).
      def embed_for_conversation(texts, chat:)
        model = settings.embeddings.model
        entry = @budget.reserve!(idempotency_key: "conversation:query_embedding:#{chat.id}:#{SecureRandom.uuid}",
                                 scope: "conversation", purpose: "query_embedding", model: model,
                                 est_input_tokens: estimate_tokens(texts.join), est_output_tokens: 0, chat_id: chat.id)
        result = @client.embed(texts, model: model, dimensions: settings.embeddings.dimensions)
        entry.settle!(input_tokens: result[:input_tokens], output_tokens: 0)
        result[:vectors]
      rescue StandardError => e
        close_entry(entry, e) if entry
        raise
      end

      # Appel JSON du pipeline (extraction du graphe). Retourne [parsed, llm_call].
      def complete_json_for_pipeline(run:, purpose:, model:, system:, prompt:, schema:, max_tokens:, idempotency_key:)
        if max_tokens.nil?
          raise ArgumentError, "max_tokens absent (#{purpose}) : config/roman_ai.yml a-t-il été modifié sans redémarrer " \
                               "le serveur ? (bin/rails restart)"
        end

        request_sha = digest(model, system, prompt, schema.to_json, max_tokens)
        cached = LlmCall.where(request_sha256: request_sha, status: "succeeded", purpose: purpose).first
        return replay(cached, run, purpose, model, request_sha) if cached

        call = start_call(run, purpose, provider_for(model), model,
                          { system_sha256: digest(system), prompt: prompt, max_tokens: max_tokens },
                          request_sha)
        entry = reserve(call, run, purpose, model, estimate_tokens(system + prompt), max_tokens, idempotency_key)
        result, ms = timed do
          @client.complete_json(model: model, system: system, prompt: prompt, schema: schema,
                                max_tokens: max_tokens)
        end
        settle(entry, result.input_tokens, result.output_tokens, result.cache_read_tokens)
        call.succeed!(response: result.text, input_tokens: result.input_tokens, output_tokens: result.output_tokens,
                      cache_read_tokens: result.cache_read_tokens, finish_reason: result.finish_reason,
                      cost_usd: entry.reload.actual_usd, duration_ms: ms)
        [result.parsed || JSON.parse(result.text), call]
      rescue StandardError => e
        fail_call(call, entry, e) if call
        raise
      end

      # Appel JSON du chatbot (rerank) : scope conversation. Retourne parsed.
      def complete_json_for_conversation(chat:, purpose:, model:, system:, prompt:, schema:, max_tokens:)
        entry = @budget.reserve!(idempotency_key: "conversation:#{purpose}:#{chat.id}:#{SecureRandom.uuid}",
                                 scope: "conversation", purpose: purpose, model: model,
                                 est_input_tokens: estimate_tokens(system + prompt), est_output_tokens: max_tokens,
                                 chat_id: chat.id)
        result = @client.complete_json(model: model, system: system, prompt: prompt, schema: schema,
                                       max_tokens: max_tokens)
        entry.settle!(input_tokens: result.input_tokens, output_tokens: result.output_tokens)
        result.parsed || JSON.parse(result.text)
      rescue StandardError => e
        close_entry(entry, e) if entry
        raise
      end

      def estimate_tokens(text)
        (text.to_s.length / 2.0).ceil # pessimiste pour le français (≈ 3,5 caractères par token)
      end

      private

      def settings = RomanAi.config

      def provider_for(_model) = RomanAi.provider

      def digest(*parts) = Digest::SHA256.hexdigest(parts.map(&:to_s).join("\u0000"))

      def timed
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        result = yield
        [result, ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round]
      end

      def start_call(run, purpose, provider, model, request, request_sha)
        LlmCall.create!(corpus_version_id: run.corpus_version_id, pipeline_run: run, purpose: purpose,
                        provider: provider, model: model, request: request, request_sha256: request_sha)
      end

      def reserve(call, run, purpose, model, est_input, est_output, key)
        @budget.reserve!(idempotency_key: key, scope: "pipeline", purpose: purpose, model: model,
                         est_input_tokens: est_input, est_output_tokens: est_output,
                         pipeline_run_id: run.id, llm_call_id: call.id)
      end

      def settle(entry, input_tokens, output_tokens, cache_read_tokens = 0)
        entry.settle!(input_tokens: input_tokens.to_i, output_tokens: output_tokens.to_i,
                      cache_read_tokens: cache_read_tokens.to_i)
      end

      # Réponse déjà payée : on la rejoue dans ce run (nouvelle trace, coût nul).
      def replay(cached, run, purpose, model, request_sha)
        call = start_call(run, purpose, cached.provider, model, { replayed_from_llm_call_id: cached.id }, request_sha)
        call.succeed!(response: cached.response, input_tokens: 0, output_tokens: 0, cost_usd: 0,
                      finish_reason: "replayed")
        [JSON.parse(cached.response), call]
      end

      def fail_call(call, entry, error)
        close_entry(entry, error) if entry
        call&.reload
        call.fail!("#{error.class}: #{error.message}".truncate(2000)) if call&.status == "in_flight"
      end

      def close_entry(entry, error)
        entry.reload
        return unless entry.status == "reserved"

        if error.class.name.match?(UNKNOWN_OUTCOME_ERRORS) || error.message.match?(UNKNOWN_OUTCOME_ERRORS)
          entry.mark_unknown!(error_code: error.class.name.truncate(60))
        else
          entry.release!(error_code: error.class.name.truncate(60))
        end
      end
    end
  end
end
