# Point d'entrée des appels IA. Le client réel (RubyLLM) peut être remplacé dans les tests :
#   Roman::Ai.client = FakeAiClient.new
module Roman
  module Ai
    class << self
      attr_writer :client
      # Générateur des réponses du chatbot (nil = RubyLLM réel). Remplaçable dans les tests.
      attr_accessor :chat_responder

      def client
        @client ||= RubyLlmClient.new
      end
    end
  end
end
