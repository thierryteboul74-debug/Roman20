require "test_helper"

# Passerelle IA : traçabilité (llm_calls), budget (réserver -> régler), cache, erreurs.
class Roman::GatewayTest < ActiveSupport::TestCase
  setup do
    @corpus = sealed_corpus!
    @run = @corpus.ingestion_run
    @gateway = Roman::Ai::Gateway.new
    @schema = Roman::KnowledgeGraph::Prompt.schema
  end

  def complete(prompt = "Passage :\n\"\"\"\nPhileas Fogg partit.\n\"\"\"", key: SecureRandom.hex)
    @gateway.complete_json_for_pipeline(run: @run, purpose: "kg_extraction", model: "gpt-4o-mini",
                                        system: "sys", prompt: prompt, schema: @schema, max_tokens: 500,
                                        idempotency_key: key)
  end

  test "embeddings du pipeline : llm_call réussi, dépense réglée au coût réel" do
    vectors = @gateway.embed_for_pipeline(%w[un deux], run: @run, idempotency_key: "k-emb")
    assert_equal 2, vectors.size
    assert_equal 1536, vectors.first.size
    call = LlmCall.where(purpose: "embedding").last
    entry = AiSpendEntry.find_by!(idempotency_key: "k-emb")
    assert_equal "succeeded", call.status
    assert_equal "settled", entry.status
    assert_equal call.id, entry.llm_call_id
    assert_equal entry.actual_usd, call.cost_usd
  end

  test "requête identique déjà réussie : rejouée sans nouvel appel ni coût" do
    parsed, first = complete
    replayed, second = complete
    assert_equal 1, @fake_ai.calls[:extraction]
    assert_equal parsed, replayed
    assert_equal "replayed", second.finish_reason
    assert_equal 0, second.cost_usd.to_f
    assert_equal first.request_sha256, second.request_sha256
  end

  test "timeout : appel en échec, dépense comptée « unknown » (prudence)" do
    install_fake_ai!(fail_on: ->(_) { true })
    @gateway = Roman::Ai::Gateway.new
    assert_raises(Faraday::TimeoutError) { complete(key: "k-timeout") }
    assert_equal "unknown", AiSpendEntry.find_by!(idempotency_key: "k-timeout").status
    assert_equal "failed", LlmCall.where(purpose: "kg_extraction").last.status
  end

  test "plafond atteint : refus AVANT tout appel au fournisseur" do
    tiny = AiBudget.create!(code: "tiny-#{SecureRandom.hex(3)}", cap_usd: 0.000001, safety_margin: 0)
    gateway = Roman::Ai::Gateway.new(budget: tiny)
    assert_raises(AiBudget::Exceeded) do
      gateway.complete_json_for_pipeline(run: @run, purpose: "kg_extraction", model: "gpt-4o-mini", system: "s",
                                         prompt: "p", schema: @schema, max_tokens: 500, idempotency_key: "k")
    end
    assert_equal 0, @fake_ai.calls[:extraction]
  end
end
