# Client IA réel, appuyé sur RubyLLM. Les clés viennent de l'environnement (initializer ruby_llm.rb).
module Roman
  module Ai
    class RubyLlmClient
      Result = Struct.new(:parsed, :text, :input_tokens, :output_tokens, :cache_read_tokens, :finish_reason,
                          keyword_init: true)

      # Retourne { vectors: [[...], ...], input_tokens: Integer }
      def embed(texts, model:, dimensions:)
        embedding = RubyLLM.embed(texts, model: model, dimensions: dimensions)
        vectors = embedding.vectors
        vectors = [vectors] unless vectors.first.is_a?(Array)
        { vectors: vectors, input_tokens: embedding.tokens&.input.to_i }
      end

      # Appel avec sortie JSON contrainte par un schéma. Retourne un Result.
      def complete_json(model:, system:, prompt:, schema:, max_tokens:)
        chat = RubyLLM.chat(model: model).with_instructions(system).with_schema(schema)
                      .with_max_output_tokens(max_tokens)
        message = chat.ask(prompt)
        Result.new(parsed: message.parsed, text: message.content.to_s,
                   input_tokens: message.tokens&.input.to_i, output_tokens: message.tokens&.output.to_i,
                   cache_read_tokens: message.tokens&.cache_read.to_i, finish_reason: message.finish_reason)
      end
    end
  end
end
