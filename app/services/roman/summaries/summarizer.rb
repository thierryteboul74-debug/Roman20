# Étape 4.5 : résumés d'une version de corpus SCELLÉE (aucune modification des chunks) :
#   1. un résumé structuré par chapitre (appels parallèles) ;
#   2. leurs embeddings (un appel par lot) ;
#   3. un synopsis du livre construit à partir des résumés de chapitres.
# Idempotent : les résumés déjà produits avec ce prompt sont réutilisés ; après une interruption,
# les réponses déjà payées sont rejouées depuis le cache de la passerelle (coût nul).
# MacroSummarizer (même mécanique) résume les chunks macro.
module Roman
  module Summaries
    class Summarizer
      MAX_CHAPTER_CHARS = 60_000

      def self.call(corpus, gateway: Roman::Ai::Gateway.new, log: ->(_msg) {})
        new(corpus, gateway, log).call
      end

      def initialize(corpus, gateway, log)
        @corpus = corpus
        @gateway = gateway
        @log = log
        @settings = RomanAi.config.summarization
        @sha = Prompt.sha256
        @prompt_version = @settings.prompt_version
      end

      # Retourne { chapters:, book: } (nombre de résumés disponibles pour ce prompt).
      def call
        existing = @corpus.corpus_summaries.for_prompt(@sha)
        missing = @corpus.chapters.includes(:children).where.not(id: existing.where(level: "chapter").select(:chapter_id)).to_a
        missing_leaves, missing_parts = missing.partition { |ch| !ch.part? || ch.children.empty? }
        unindexed, missing_leaves = missing_leaves.partition { |ch| ch.leaf? && !chunked_chapter_ids.include?(ch.id) }
        unless missing.empty? && existing.book.exists?
          within_run do |run|
            store_unindexed_summaries(run, unindexed) if unindexed.any?
            create_chapter_summaries(run, missing_leaves) if missing_leaves.any?
            create_part_summaries(run, missing_parts) if missing_parts.any?
            create_book_summary(run) unless existing.book.exists?
          end
        end
        { chapters: existing.where(level: "chapter").count, book: existing.book.count }
      end

      private

      def expected_items = @corpus.chapters.count

      def item_key(item) = item.position

      # Un échec met le run en pause (motif « error ») au lieu de le laisser « en cours » : il ne bloque plus rien
      # (suppression du livre…) et la reprise suivante le relance, réponses déjà payées rejouées depuis le cache.
      def within_run
        run = open_run
        yield run
        run.succeed!
      rescue StandardError => e
        run&.reload
        run.pause!("error", "#{e.class}: #{e.message}".truncate(1000)) if run&.status == "running"
        raise
      end

      def open_run
        open = @corpus.pipeline_runs.where(kind: "summarization", status: %w[running paused]).first
        if open&.prompt_sha256 == @sha
          open.resume! if open.status == "paused"
          return open
        end

        open&.cancel!("remplacé : autre prompt de résumé")
        PipelineRun.create!(book: @corpus.book, corpus_version: @corpus, kind: "summarization",
                            generation_model: @settings.model, prompt_version: @prompt_version,
                            prompt_sha256: @sha, chunks_expected: expected_items,
                            ai_config: RomanAi.snapshot, started_at: Time.current)
      end

      NO_CONTENT = "(aucun contenu narratif : page de titre, table ou mentions de l'éditeur)".freeze

      # Vecteurs des résumés non vides ; un résumé vide (pages hors récit) n'a pas de vecteur (nil) et
      # n'est donc jamais trouvé par la recherche vectorielle.
      def embed(run, texts, label)
        present = texts.each_index.select { |i| texts[i].present? }
        return Array.new(texts.size) if present.empty?

        vectors = @gateway.embed_for_pipeline(present.map { |i| texts[i] }, run: run,
                                              idempotency_key: "pipeline:#{label}_embedding:run#{run.id}:#{SecureRandom.hex(4)}")
        Array.new(texts.size).tap { |all| present.each_with_index { |i, j| all[i] = vectors[j] } }
      end

      def chunked_chapter_ids = (@chunked_chapter_ids ||= @corpus.chunks.distinct.pluck(:chapter_id).to_set)

      # Chapitre sans chunk : paratexte d'édition que le découpage n'indexe pas (page de titre, table des matières,
      # notice de l'éditeur : StructureParser#paratext?). Rien à résumer : un résumé vide (NO_CONTENT, sans
      # vecteur) est enregistré SANS appel IA, pour que la série de résumés reste complète.
      def store_unindexed_summaries(run, chapters)
        CorpusSummary.transaction do
          chapters.each do |chapter|
            insert(run, level: "chapter", chapter: chapter, position: chapter.position, parsed: {}, content: NO_CONTENT,
                        call: nil, embedding: nil)
          end
        end
        @log.call("Résumés de chapitres : #{chapters.size} section(s) hors œuvre, sans appel IA")
      end

      def create_chapter_summaries(run, chapters)
        results = summarize_in_parallel(run, chapters) { |chapter| summarize_item(run, chapter) }
        store_chapter_summaries(run, results)
        @log.call("Résumés de chapitres : #{results.size} créés")
      end

      def create_part_summaries(run, parts)
        by_chapter = @corpus.corpus_summaries.for_prompt(@sha).chapters.includes(:chapter).index_by(&:chapter_id)
        pairs = parts.filter_map do |part|
          children = part.children.filter_map { |child| by_chapter[child.id] }
          [part, children] if children.any?
        end
        return if pairs.empty?

        results = summarize_in_parallel(run, pairs) do |part, children|
          summarize_part_item(run, part, children)
        end
        store_chapter_summaries(run, results)
        @log.call("Résumés de parties : #{results.size} créés")
      end

      def store_chapter_summaries(run, results)
        vectors = embed(run, results.map { |r| r[:text] }, "summary")
        CorpusSummary.transaction do
          results.zip(vectors).each do |r, vector|
            insert(run, level: "chapter", chapter: r[:item], position: r[:item].position, parsed: r[:parsed],
                        content: r[:parsed]["summary"], call: r[:call], embedding: vector)
          end
        end
      end

      # Appels parallèles (concurrency) ; la première erreur arrête les autres workers puis remonte.
      def summarize_in_parallel(run, items, &block)
        results = Roman::Parallel.map(items, concurrency: @settings.concurrency) do |item|
          block ? block.call(item) : summarize_item(run, item)
        end
        results.sort_by { |r| item_key(r[:item]) }
      end

      def summarize_item(run, chapter)
        text = @corpus.content[chapter.start_char...chapter.end_char].to_s.truncate(MAX_CHAPTER_CHARS)
        parsed, call = @gateway.complete_json_for_pipeline(
          run: run, purpose: "summary", model: @settings.model, system: Prompt::CHAPTER_SYSTEM,
          prompt: Prompt.chapter_user(chapter, text), schema: Prompt.chapter_schema,
          max_tokens: @settings.chapter_max_output_tokens,
          idempotency_key: "pipeline:summary:cv#{@corpus.id}:ch#{chapter.id}:#{@sha[0, 12]}:#{SecureRandom.hex(4)}"
        )
        { item: chapter, parsed: parsed, call: call, text: parsed["summary"].to_s }
      end

      def summarize_part_item(run, part, children)
        parsed, call = @gateway.complete_json_for_pipeline(
          run: run, purpose: "summary", model: @settings.model, system: Prompt::PART_SYSTEM,
          prompt: Prompt.part_user(part, children), schema: Prompt.chapter_schema,
          max_tokens: @settings.part_max_output_tokens,
          idempotency_key: "pipeline:summary:cv#{@corpus.id}:part#{part.id}:#{@sha[0, 12]}:#{SecureRandom.hex(4)}"
        )
        { item: part, parsed: parsed, call: call, text: parsed["summary"].to_s }
      end

      def create_book_summary(run)
        # Les résumés vides (pages hors récit) n'apportent rien au synopsis.
        chapters = @corpus.corpus_summaries.for_prompt(@sha).chapters.joins(:chapter).includes(:chapter)
                          .where.not(chapters: { kind: "part" }).where.not(content: NO_CONTENT).to_a
        chapters = @corpus.corpus_summaries.for_prompt(@sha).chapters.includes(:chapter).to_a if chapters.empty?
        parsed, call = @gateway.complete_json_for_pipeline(
          run: run, purpose: "summary", model: @settings.model, system: Prompt::BOOK_SYSTEM,
          prompt: Prompt.book_user(chapters), schema: Prompt.book_schema, max_tokens: @settings.book_max_output_tokens,
          idempotency_key: "pipeline:summary:cv#{@corpus.id}:book:#{@sha[0, 12]}:#{SecureRandom.hex(4)}"
        )
        content = [parsed["synopsis"],
                   ("Dénouement : #{parsed['ending']}" if parsed["ending"].present?)].compact.join("\n\n")
        vector = embed(run, [content], "summary").first
        insert(run, level: "book", position: 0, parsed: parsed, content: content, call: call, embedding: vector)
        @log.call("Synopsis du livre créé")
      end

      def insert(run, level:, position:, parsed:, content:, call:, embedding:, chapter: nil, chunk: nil)
        CorpusSummary.create!(corpus_version: @corpus, pipeline_run: run, level: level, chapter: chapter,
                              chunk: chunk, chunk_level: chunk&.level, position: position,
                              content: content.presence || NO_CONTENT,
                              structured: parsed.except("summary", "synopsis"), embedding: embedding,
                              model: @settings.model, prompt_version: @prompt_version,
                              prompt_sha256: @sha, llm_call: call)
      end
    end
  end
end
