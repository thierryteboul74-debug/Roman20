# RubyLLM — la clé API est lue UNIQUEMENT dans l'environnement (jamais en dur).
# Roman 2.0 : modèles par défaut tirés de config/roman_ai.yml (configuration IA unique).
# NE PAS lancer `rails g ruby_llm:install` : il remplacerait les migrations chats/messages de l'équipe.
RubyLLM.configure do |config|
  config.openai_api_key = ENV.fetch("OPENAI_API_KEY", nil)
end

Rails.application.config.after_initialize do
  ai = Rails.configuration.x.roman_ai
  RubyLLM.configure do |config|
    config.default_model = ai.chat.model
    config.default_embedding_model = ai.embeddings.model
  end
end
