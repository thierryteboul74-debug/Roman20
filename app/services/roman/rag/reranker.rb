# Rerank des meilleures unités méso (RRF) en UN appel (gpt-4o-mini, voir config/roman_ai.yml), critères par intention
# (repris du reranker v2.2 du labo). Score final = poids × rerank + (1 − poids) × RRF normalisé.
# En cas d'échec de l'appel, on garde l'ordre RRF (dégradation douce).
module Roman
  module Rag
    class Reranker
      CRITERIA = {
        identification: "Valorise les passages qui disent QUI est l'entité (identité, fonction, origine, rôle).",
        relation: "Valorise les interactions directes et les liens explicites entre les entités citées.",
        chronology: "Valorise les dates, jalons temporels et successions d'événements.",
        causality: "Valorise les causes, motivations et conséquences.",
        explanation: "Valorise les définitions et explications du mécanisme demandé.",
        exploration: "Valorise le contexte large et la description de la situation.",
        # Question d'interprétation (sens de l'œuvre, caractère, intention) : aucun passage n'y répond
        # directement ; on cherche ce qui permet de l'étayer.
        interpretation: "Aucun passage ne répond directement à une question d'interprétation : valorise ceux qui " \
                        "permettent de l'étayer (un thème, un ton, un choix du narrateur, un trait ou l'évolution " \
                        "d'un personnage, une scène révélatrice), plutôt qu'une réponse directe.",
        general: "Valorise la réponse directe et précise à la question."
      }.freeze

      SCHEMA = {
        type: "object", additionalProperties: false, required: ["scores"],
        properties: { scores: { type: "array", items: {
          type: "object", additionalProperties: false, required: %w[id score],
          properties: { id: { type: "integer" }, score: { type: "number" } }
        } } }
      }.freeze

      def initialize(chat:, gateway: Roman::Ai::Gateway.new)
        @chat = chat
        @gateway = gateway
        @settings = RomanAi.config.reranking
      end

      def call(question, candidates, intent:)
        pool = candidates.first(@settings.candidates)
        scores = @settings.enabled ? llm_scores(question, pool, intent) : {}
        pool.each do |c|
          c.rerank_score = scores[c.chunk.id]
          c.final_score = if c.rerank_score
                            ((@settings.weight * c.rerank_score) + ((1 - @settings.weight) * c.normalized_rrf)).round(4)
                          else
                            c.normalized_rrf
                          end
        end
        pool.sort_by { |c| -c.final_score }
      end

      private

      def llm_scores(question, pool, intent)
        passages = pool.map { |c| "[#{c.chunk.id}] #{c.chunk.content.squish.truncate(900)}" }.join("\n\n")
        parsed = @gateway.complete_json_for_conversation(
          chat: @chat, purpose: "rerank", model: @settings.model, max_tokens: @settings.max_output_tokens, schema: SCHEMA,
          system: "Tu es un juge de pertinence strict pour un moteur de recherche littéraire. " \
                  "Note chaque passage de 0 à 1 selon qu'il permet de répondre à la question. " \
                  "#{CRITERIA.fetch(intent, CRITERIA[:general])} Pénalise les simples mentions sans information utile.",
          prompt: "Question : #{question}\n\nPassages :\n#{passages}"
        )
        parsed["scores"].to_h { |s| [s["id"].to_i, s["score"].to_f.clamp(0, 1)] }
      rescue StandardError => e
        Rails.logger.warn("[Roman::Rag::Reranker] rerank indisponible, ordre RRF conservé : #{e.class}: #{e.message}")
        {}
      end
    end
  end
end
