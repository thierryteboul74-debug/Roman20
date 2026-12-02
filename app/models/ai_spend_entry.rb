# Une dépense IA : réservée avant l'appel, puis réglée au coût réel (K4). Une fois réglée,
# elle ne change plus jamais (K7) ; une erreur se corrige par AiBudget#adjust!.
class AiSpendEntry < ApplicationRecord
  STATUSES = %w[reserved settled released unknown].freeze

  belongs_to :ai_budget
  belongs_to :adjusted_entry, class_name: "AiSpendEntry", foreign_key: :adjusts_entry_id, optional: true
  belongs_to :pipeline_run, optional: true
  belongs_to :llm_call, optional: true

  validates :status, inclusion: { in: STATUSES }

  def readonly?
    super || (persisted? && %w[settled released].include?(status_in_database))
  end

  # Règle au coût RÉEL, calculé avec le tarif enregistré dans l'entrée. Idempotent : un second
  # appel ne change rien (l'entrée est verrouillée puis relue).
  def settle!(input_tokens:, output_tokens:, cache_read_tokens: 0, provider_request_id: nil)
    transaction(requires_new: true) do
      entry = self.class.lock.find(id)
      return entry unless %w[reserved unknown].include?(entry.status)

      actual = entry.cost_for(input_tokens, output_tokens, cache_read_tokens)
      was_unknown = entry.status == "unknown"
      entry.update!(status: "settled", actual_usd: actual, input_tokens: input_tokens, output_tokens: output_tokens,
                    cache_read_tokens: cache_read_tokens, provider_request_id: provider_request_id,
                    settled_at: Time.current)
      entry.ai_budget.apply_movement!(reserved_delta: was_unknown ? 0 : -entry.reserved_usd,
                                      spent_delta: was_unknown ? actual - entry.reserved_usd : actual)
      entry
    end
  end

  # Coût réel (USD) avec le tarif ENREGISTRÉ dans l'entrée (jamais le tarif courant).
  def cost_for(input_tokens, output_tokens, cache_read_tokens = 0)
    total = (input_tokens * price_input_per_mtok) + (output_tokens * price_output_per_mtok) +
            (cache_read_tokens * (price_cache_read_per_mtok || 0))
    (total / 1_000_000 * batch_multiplier).round(6)
  end

  # Appel non facturé (erreur avant traitement) : la réservation est libérée.
  def release!(error_code: nil)
    finish_reservation!("released", error_code: error_code) { |e| [-e.reserved_usd, 0] }
  end

  # Timeout / coupure : facturation inconnue -> le montant réservé est compté comme dépensé (pessimiste).
  def mark_unknown!(error_code: nil)
    finish_reservation!("unknown", error_code: error_code) { |e| [-e.reserved_usd, e.reserved_usd] }
  end

  private

  def finish_reservation!(new_status, error_code:)
    transaction(requires_new: true) do
      entry = self.class.lock.find(id)
      return entry unless entry.status == "reserved"

      reserved_delta, spent_delta = yield(entry)
      attributes = { status: new_status, error_code: error_code }
      attributes.merge!(actual_usd: 0, settled_at: Time.current) if new_status == "released"
      entry.update!(attributes)
      entry.ai_budget.apply_movement!(reserved_delta: reserved_delta, spent_delta: spent_delta)
      entry
    end
  end
end
