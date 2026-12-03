require "test_helper"

# K4 (budget) et K7 (immutabilité des dépenses).
class Roman::BudgetTest < ActiveSupport::TestCase
  def budget(cap: 10, margin: 0)
    AiBudget.create!(code: "test-#{SecureRandom.hex(4)}", cap_usd: cap, safety_margin: margin)
  end

  def run_id
    @run_id ||= sealed_corpus!.ingestion_run.id
  end

  def reserve(b, key: SecureRandom.hex(4), input: 1_000_000, output: 0)
    b.reserve!(idempotency_key: key, scope: "pipeline", purpose: "embedding", model: "gpt-4o-mini",
               est_input_tokens: input, est_output_tokens: output, pipeline_run_id: run_id)
  end

  test "réservation : tarif historisé, compteur mis à jour, marge de sécurité appliquée" do
    b = budget(cap: 1, margin: 0.5) # plafond effectif 0,50 $
    entry = reserve(b) # 1 M tokens × 0,15 $ = 0,15 $
    assert_equal BigDecimal("0.15"), entry.reserved_usd
    assert_equal BigDecimal("0.15"), entry.price_input_per_mtok
    assert_equal "2026-12-01", entry.pricing_version
    assert_equal BigDecimal("0.15"), b.reload.reserved_usd
    reserve(b); reserve(b)
    assert_raises(AiBudget::Exceeded) { reserve(b) } # 0,60 > 0,50
  end

  test "règlement au coût réel, idempotent ; libération ; unknown pessimiste puis rapprochement" do
    b = budget
    settled = reserve(b)
    settled.settle!(input_tokens: 400_000, output_tokens: 0)
    settled.settle!(input_tokens: 999_999, output_tokens: 0) # second règlement : sans effet
    assert_equal BigDecimal("0.06"), settled.reload.actual_usd
    released = reserve(b)
    released.release!(error_code: "http_400")
    unknown = reserve(b)
    unknown.mark_unknown!(error_code: "timeout")
    b.reload
    assert_equal 0, b.reserved_usd
    assert_equal BigDecimal("0.21"), b.spent_usd # 0,06 réel + 0,15 pessimiste
    unknown.settle!(input_tokens: 100_000, output_tokens: 0) # rapprochement : 0,015 réel
    assert_equal BigDecimal("0.075"), b.reload.spent_usd
    assert_equal({ reserved_gap: 0, spent_gap: 0 }, b.reconciliation)
  end

  test "coût réel supérieur à la réservation : budget épuisé, réservation suivante refusée" do
    b = budget(cap: 0.2)
    entry = reserve(b) # 0,15 réservé
    entry.settle!(input_tokens: 2_000_000, output_tokens: 0) # 0,30 réel
    assert_equal "exhausted", b.reload.status
    assert_raises(AiBudget::Exceeded) { reserve(b, input: 1) }
  end

  test "idempotence : une clé déjà utilisée est refusée sans laisser de réservation orpheline" do
    b = budget
    reserve(b, key: "pipeline:embedding:gv1:chunk1:try1")
    assert_raises(ActiveRecord::RecordNotUnique) { reserve(b, key: "pipeline:embedding:gv1:chunk1:try1") }
    assert_equal BigDecimal("0.15"), b.reload.reserved_usd
  end

  test "K7 : une dépense réglée est immuable et indestructible ; correction par écriture compensatoire" do
    b = budget
    entry = reserve(b)
    entry.settle!(input_tokens: 1_000_000, output_tokens: 0, provider_request_id: "req_1")
    assert_raises(ActiveRecord::ReadOnlyRecord) { entry.reload.update!(actual_usd: 0) }
    assert_db_rejects(/transition settled -> released interdite/) { AiSpendEntry.where(id: entry.id).update_all(status: "released") }
    assert_db_rejects(/suppression de la dépense/) { AiSpendEntry.where(id: entry.id).delete_all }
    assert_db_rejects(/TRUNCATE interdit sur ai_spend_entries/) { ActiveRecord::Base.connection.execute("TRUNCATE ai_spend_entries CASCADE") }
    other = reserve(b)
    assert_db_rejects(/colonnes immuables modifiées/) do
      AiSpendEntry.where(id: other.id).update_all(status: "released", actual_usd: 0, settled_at: Time.current, price_input_per_mtok: 0)
    end
    assert_db_rejects(/transition reserved -> reserved interdite/) { AiSpendEntry.where(id: other.id).update_all(model: "autre") }
    assert_db_rejects(/index_ai_spend_entries_provider_request/) do
      other.settle!(input_tokens: 1, output_tokens: 0, provider_request_id: "req_1")
    end
    b.adjust!(entry, delta_usd: BigDecimal("-0.05"), reason: "tarif corrigé")
    assert_equal BigDecimal("0.10"), b.reload.spent_usd
    assert_db_rejects(/ase_adjustment_shape/) do
      AiSpendEntry.create!(ai_budget: b, idempotency_key: "adj-x", entry_kind: "adjustment", scope: "pipeline",
                           purpose: "embedding", provider: "openai", model: "gpt-4o-mini", status: "settled",
                           reserved_usd: 0, actual_usd: -1, price_input_per_mtok: 0, price_output_per_mtok: 0,
                           pricing_version: "x", pricing_source: "x", est_input_tokens: 0, est_output_tokens: 0,
                           pipeline_run_id: run_id, reserved_at: Time.current, settled_at: Time.current)
    end
  end

  test "conversation vs pipeline : le rattachement obligatoire dépend du scope" do
    b = budget
    assert_db_rejects(/ase_scope_purpose/) do
      b.reserve!(idempotency_key: "c1", scope: "conversation", purpose: "chat_answer", model: "gpt-4o-mini",
                 est_input_tokens: 10, est_output_tokens: 10)
    end
    entry = b.reserve!(idempotency_key: "c2", scope: "conversation", purpose: "chat_answer", model: "gpt-4o-mini",
                       est_input_tokens: 10, est_output_tokens: 10, chat_id: 123, message_id: 456)
    assert_equal 123, entry.chat_id
  end
end

# K4 : 20 réservations SIMULTANÉES (connexions distinctes) sur un budget qui n'en permet que 7.
class Roman::BudgetConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  teardown { purge_committed_roman_data! }

  test "le plafond résiste aux réservations concurrentes" do
    run_id = sealed_corpus!.ingestion_run.id
    budget = AiBudget.create!(code: "concurrence", cap_usd: 1.05, safety_margin: 0) # 7 × 0,15 $
    start = Queue.new
    results = Queue.new
    threads = 20.times.map do |i|
      Thread.new do
        start.pop
        ActiveRecord::Base.connection_pool.with_connection do
          budget.reserve!(idempotency_key: "k#{i}", scope: "pipeline", purpose: "embedding", model: "gpt-4o-mini",
                          est_input_tokens: 1_000_000, est_output_tokens: 0, pipeline_run_id: run_id)
          results << :ok
        rescue AiBudget::Exceeded
          results << :refused
        end
      end
    end
    20.times { start << true }
    threads.each(&:join)
    outcomes = Array.new(20) { results.pop }
    assert_equal 7, outcomes.count(:ok)
    assert_equal 13, outcomes.count(:refused)
    assert_equal BigDecimal("1.05"), budget.reload.reserved_usd
    assert_equal 7, budget.spend_entries.count
  end
end
