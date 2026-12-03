# Budget IA de campagne (K4). Le plafond est protégé contre les appels simultanés par un
# UPDATE conditionnel ATOMIQUE : PostgreSQL verrouille la ligne et réévalue la condition sur la
# valeur à jour, donc deux réservations concurrentes ne peuvent pas dépasser ensemble le plafond.
class AiBudget < ApplicationRecord
  class Exceeded < StandardError; end

  STATUSES = %w[open exhausted closed].freeze

  has_many :spend_entries, class_name: "AiSpendEntry"

  validates :code, presence: true
  validates :status, inclusion: { in: STATUSES }

  # Budget de la campagne en cours (config/roman_ai.yml > budget).
  def self.current
    settings = RomanAi.config.budget
    find_or_create_by!(code: settings.code) do |budget|
      budget.cap_usd = settings.cap_usd
      budget.safety_margin = settings.safety_margin
    end
  end

  # Coût en USD pour un nombre de tokens, au tarif de config/roman_ai.yml.
  def self.cost_for(model:, input_tokens:, output_tokens:, use_batch: false)
    prices = RomanAi.price_for(model)
    multiplier = use_batch ? RomanAi.config.pricing.batch_multiplier : 1
    (((input_tokens * prices[:input]) + (output_tokens * prices[:output])) / 1_000_000.0 * multiplier).round(6)
  end

  def effective_cap
    cap_usd * (1 - safety_margin)
  end

  # Réserve le coût estimé AVANT l'appel API. Lève Exceeded si le plafond serait dépassé.
  def reserve!(idempotency_key:, scope:, purpose:, model:, est_input_tokens:, est_output_tokens:,
               use_batch: false, **links)
    prices = RomanAi.price_for(model)
    estimate = self.class.cost_for(model: model, input_tokens: est_input_tokens,
                                   output_tokens: est_output_tokens, use_batch: use_batch)
    transaction(requires_new: true) do
      reserved = self.class.where(id: id, status: "open")
                     .where("spent_usd + reserved_usd + ? <= cap_usd * (1 - safety_margin)", estimate)
                     .update_all(["reserved_usd = reserved_usd + ?, updated_at = now()", estimate])
      if reserved.zero?
        raise Exceeded,
              "budget #{code} : réservation de #{estimate} $ refusée (plafond effectif #{effective_cap} $)"
      end

      spend_entries.create!(
        idempotency_key: idempotency_key, scope: scope, purpose: purpose, model: model,
        provider: provider_for(model), use_batch: use_batch, status: "reserved", reserved_usd: estimate,
        price_input_per_mtok: prices[:input], price_output_per_mtok: prices[:output],
        price_cache_read_per_mtok: prices[:cache_read],
        batch_multiplier: use_batch ? RomanAi.config.pricing.batch_multiplier : 1,
        pricing_version: RomanAi.config.pricing.version, pricing_source: RomanAi.config.pricing.source,
        est_input_tokens: est_input_tokens, est_output_tokens: est_output_tokens,
        reserved_at: Time.current, **links
      )
    end
  end

  # Applique un mouvement sur les compteurs (utilisé par AiSpendEntry). Passe le budget en
  # 'exhausted' si le plafond effectif est atteint.
  def apply_movement!(reserved_delta:, spent_delta:)
    self.class.where(id: id).update_all([<<~SQL.squish, reserved_delta, spent_delta, spent_delta])
      reserved_usd = reserved_usd + ?, spent_usd = spent_usd + ?,
      status = CASE WHEN status = 'open' AND spent_usd + ? >= cap_usd * (1 - safety_margin)
                    THEN 'exhausted' ELSE status END,
      updated_at = now()
    SQL
    reload
  end

  # Correction comptable par écriture compensatoire (K7) : jamais de modification d'une dépense réglée.
  def adjust!(entry, delta_usd:, reason:)
    transaction(requires_new: true) do
      spend_entries.create!(
        idempotency_key: "adjustment:#{entry.id}:#{SecureRandom.uuid}", entry_kind: "adjustment",
        adjusts_entry_id: entry.id, adjustment_reason: reason, scope: entry.scope, purpose: entry.purpose,
        provider: entry.provider, model: entry.model, status: "settled", reserved_usd: 0, actual_usd: delta_usd,
        price_input_per_mtok: entry.price_input_per_mtok, price_output_per_mtok: entry.price_output_per_mtok,
        pricing_version: entry.pricing_version, pricing_source: entry.pricing_source,
        est_input_tokens: 0, est_output_tokens: 0, pipeline_run_id: entry.pipeline_run_id,
        chat_id: entry.chat_id, reserved_at: Time.current, settled_at: Time.current
      )
      apply_movement!(reserved_delta: 0, spent_delta: delta_usd)
    end
  end

  # Rapprochement : les compteurs doivent égaler les sommes des écritures. Retourne les écarts.
  def reconciliation
    entries = spend_entries
    expected_reserved = entries.where(status: "reserved").sum(:reserved_usd)
    expected_spent = entries.where(status: "settled").sum(:actual_usd) +
                     entries.where(status: "unknown").sum(:reserved_usd)
    reload
    { reserved_gap: (reserved_usd - expected_reserved).round(6), spent_gap: (spent_usd - expected_spent).round(6) }
  end

  private

  def provider_for(_model)
    RomanAi.provider
  end
end
