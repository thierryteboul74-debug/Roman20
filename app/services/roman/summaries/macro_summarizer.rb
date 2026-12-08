# Étape 4.5 (option 2) : résumé de chaque chunk MACRO (épisode de quelques pages) d'une version de corpus
# scellée. Niveau intermédiaire entre le passage méso (détail) et le chapitre (vue d'ensemble).
# Même mécanique que les résumés de chapitres : appels parallèles, embeddings par lot, insertion seule,
# run 'summarization' dédié (empreinte de prompt propre), reprise sans repayer (cache de la passerelle).
module Roman
  module Summaries
    class MacroSummarizer < Summarizer
      def initialize(corpus, gateway, log)
        super
        @sha = Prompt.macro_sha256
        @prompt_version = @settings.macro_prompt_version
      end

      # Retourne le nombre de résumés macro disponibles pour ce prompt.
      def call
        existing = @corpus.corpus_summaries.for_prompt(@sha).macros
        missing = @corpus.chunks.macro.where.not(id: existing.select(:chunk_id)).includes(:chapter).order(:position).to_a
        if missing.any?
          within_run do |run|
            results = summarize_in_parallel(run, missing)
            vectors = embed(run, results.map { |r| r[:text] }, "macro")
            CorpusSummary.transaction do
              results.zip(vectors).each do |r, vector|
                insert(run, level: "macro", chunk: r[:item], position: r[:item].position, parsed: r[:parsed],
                            content: r[:parsed]["summary"], call: r[:call], embedding: vector)
              end
            end
            @log.call("Résumés d'épisodes (macro) : #{results.size} créés")
          end
        end
        existing.count
      end

      private

      def item_key(item) = item.start_char

      def summarize_item(run, chunk)
        parsed, call = @gateway.complete_json_for_pipeline(
          run: run, purpose: "summary", model: @settings.model, system: Prompt::MACRO_SYSTEM,
          prompt: Prompt.macro_user(chunk), schema: Prompt.chapter_schema, max_tokens: @settings.macro_max_output_tokens,
          idempotency_key: "pipeline:summary:cv#{@corpus.id}:macro#{chunk.id}:#{@sha[0, 12]}:#{SecureRandom.hex(4)}"
        )
        { item: chunk, parsed: parsed, call: call, text: parsed["summary"].to_s }
      end

      def expected_items = @corpus.chunks.macro.count
    end
  end
end
