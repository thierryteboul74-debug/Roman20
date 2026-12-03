# Accès en lecture à config/roman_ai.yml : RomanAi.config.embeddings.model, RomanAi.price_for(model)…
module RomanAi
  module_function

  def config
    Rails.configuration.x.roman_ai
  end

  # Instantané complet de la configuration (Hash), enregistré dans pipeline_runs.ai_config.
  def snapshot
    Rails.application.config_for(:roman_ai).deep_stringify_keys
  end

  # Tarif d'un modèle, en USD par million de tokens : { input:, output:, cache_read: }
  def price_for(model)
    prices = config.pricing.models[model.to_sym] || config.pricing.models[model.to_s]
    raise ArgumentError, "tarif inconnu pour le modèle #{model} (config/roman_ai.yml)" unless prices

    prices.to_h.symbolize_keys
  end

  # Fournisseur unique des appels IA (OpenAI), lu dans la configuration.
  def provider
    config.chat.provider
  end

  # Vérifie que la dimension configurée correspond à la colonne chunks.embedding.
  def check_embedding_dimensions!
    column = Chunk.columns_hash["embedding"]
    expected = "vector(#{config.embeddings.dimensions})"
    return if column.sql_type == expected

    raise "roman_ai.yml : embeddings.dimensions (#{expected}) ≠ chunks.embedding (#{column.sql_type})"
  end
end
