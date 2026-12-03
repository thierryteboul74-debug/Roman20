# Roman 2.0 : durée prévisible des appels IA du pipeline (estimation avant lancement, temps restant).
# Durée « murale » par appel = durée moyenne d'un appel / nombre d'appels simultanés (concurrency).
# La durée moyenne vient des appels déjà PAYÉS en base (les rejoués, instantanés, sont exclus) ;
# à défaut, des valeurs mesurées sur le roman pilote (étape 5).
module Roman
  module DurationModel
    DEFAULT_CALL_SECONDS = { "embedding" => 2.0, "summary" => 7.6, "kg_extraction" => 5.1 }.freeze
    MIN_SAMPLE = 5
    INGESTION_SECONDS = 15 # extraction du texte, nettoyage et découpage (local)

    module_function

    def call_seconds(purpose)
      scope = LlmCall.where(purpose: purpose, status: "succeeded").where.not(duration_ms: nil)
                     .where("finish_reason IS DISTINCT FROM 'replayed'")
      return DEFAULT_CALL_SECONDS.fetch(purpose, 3.0) if scope.limit(MIN_SAMPLE).count < MIN_SAMPLE

      scope.average(:duration_ms).to_f / 1000
    end

    def concurrency(purpose)
      case purpose
      when "kg_extraction" then RomanAi.config.kg_extraction.concurrency
      when "summary" then RomanAi.config.summarization.concurrency
      else 1
      end.to_i.clamp(1, 64)
    end

    # Secondes « murales » pour un appel, compte tenu du parallélisme.
    def wall_seconds_per_call(purpose) = call_seconds(purpose) / concurrency(purpose)

    def seconds_for(purpose, calls) = (calls.to_i * wall_seconds_per_call(purpose)).round
  end
end
