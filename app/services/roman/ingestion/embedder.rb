# Étape 2 : embeddings OpenAI des micro-chunks SANS embedding (reprise possible à tout moment).
# Une clé d'idempotence par lot et par tentative ; chaque lot est tracé dans llm_calls et ai_spend_entries.
module Roman
  module Ingestion
    class Embedder
      def self.call(corpus, gateway: Roman::Ai::Gateway.new)
        new(corpus, gateway).call
      end

      def initialize(corpus, gateway)
        @corpus = corpus
        @gateway = gateway
      end

      def call
        pending = @corpus.chunks.micro.where(embedding: nil).order(:position).to_a
        pending.each_slice(RomanAi.config.ingestion.embedding_batch_size).with_index do |batch, index|
          key = "pipeline:embedding:cv#{@corpus.id}:batch#{batch.first.id}-#{batch.last.id}:#{SecureRandom.hex(4)}"
          vectors = @gateway.embed_for_pipeline(batch.map(&:content), run: @corpus.ingestion_run, idempotency_key: key)
          Chunk.transaction do
            batch.zip(vectors).each { |chunk, vector| chunk.update!(embedding: vector, embedded_at: Time.current) }
          end
          yield(index + 1, (pending.size / RomanAi.config.ingestion.embedding_batch_size.to_f).ceil) if block_given?
        end
        pending.size
      end
    end
  end
end
