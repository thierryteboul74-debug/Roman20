# Recherche hybride sur la version de corpus du graphe ACTIF du livre (étape 4.5) :
#  canaux micro : V1 vecteur(question) · V2 vecteur(question enrichie) · L1 plein texte(question)
#                 · L2 plein texte(mots-clés) · G GraphRAG (preuves et mentions des entités reconnues) ;
#  fusion RRF (k = 60), puis REGROUPEMENT en unités méso (un passage méso = plusieurs micro-chunks :
#  plus de contexte, plus de doublons) ; score d'unité = meilleur micro + ½ du 2e + ¼ du 3e.
#  Chapitres candidats (pour les résumés) : chapitres des meilleures unités, vecteur sur les résumés de
#  chapitres, co-présence des entités dans le graphe — fusionnés par RRF.
module Roman
  module Rag
    class Retriever
      Candidate = Struct.new(:chunk, :channels, :rrf_score, :normalized_rrf, :rerank_score, :final_score, :micro_ids,
                             keyword_init: true)
      Retrieval = Struct.new(:candidates, :facts, :entity_matches, :active_channels, :analysis, :chapter_ids,
                             :macro_ids, :navigator, :entity_ids, keyword_init: true)

      GRAPH_INTENTS = %i[identification relation chronology exploration interpretation].freeze
      UNIT_WEIGHTS = [1.0, 0.5, 0.25].freeze

      def initialize(graph_version, chat:, gateway: Roman::Ai::Gateway.new, perspective: Perspective.new)
        @graph = graph_version
        @corpus = graph_version.corpus_version
        @chat = chat
        @gateway = gateway
        @settings = RomanAi.config.retrieval
        @perspective = perspective
        @allowed_chapter_ids = perspective.allowed_chapter_ids(@corpus)
        @navigator = GraphNavigator.new(graph_version, allowed_chapter_ids: @allowed_chapter_ids,
                                                       min_fact_confidence: self.class.quality.min_fact_confidence)
      end

      # Seuils du contrôle qualité (config/roman_ai.yml, retrieval.quality)
      def self.quality = RomanAi.config.retrieval.quality

      # analysis et query_vectors peuvent être fournis par l'appelant (Answerer : déjà calculés pour le cache).
      def call(question, preferred_entity_ids: [], analysis: nil, query_vectors: nil)
        analysis ||= QueryAnalyzer.call(question)
        query_vectors ||= self.class.embed(analysis, chat: @chat, gateway: @gateway)
        preferred_entity_ids = [@perspective.entity.id, *preferred_entity_ids] if @perspective.character?
        matches = Roman::AliasResolver.new(@graph, preferred_entity_ids: preferred_entity_ids).resolve(question)
        entity_ids = matches.map(&:entity_id).uniq
        channels = {
          vector_question: vector_hits(query_vectors[0]),
          vector_enriched: vector_hits(query_vectors[1]),
          text_question: text_hits(analysis.original),
          text_keywords: analysis.keywords.any? ? text_hits(analysis.keywords.join(" ")) : []
        }
        facts = []
        if graph_channel?(analysis, matches)
          facts = @navigator.facts(entity_ids)
          channels[:graph] = graph_chunk_ids(facts, entity_ids)
        end
        channels[:persona] = @perspective.character_chunk_ids(@graph, limit: @settings.per_channel_limit) if @perspective.character?
        active = channels.reject { |_, ids| ids.empty? }
        units = group_into_units(fuse(active))
        Retrieval.new(candidates: units, facts: facts, entity_matches: matches, active_channels: active.keys,
                      analysis: analysis, entity_ids: entity_ids, navigator: @navigator,
                      chapter_ids: rank_chapters(units, query_vectors[0], entity_ids),
                      macro_ids: rank_macros(units, query_vectors[0]))
      end

      # Vecteurs de la question d'origine et de la question enrichie (un seul appel d'embeddings).
      def self.embed(analysis, chat:, gateway:)
        gateway.embed_for_conversation([analysis.original, analysis.enriched], chat: chat)
      end

      # Résumés de chapitres et synopsis de la version de corpus (prompt courant, sinon dernière série complète).
      def self.chapter_summaries(corpus)
        sha = served_prompt_sha(corpus, Roman::Summaries::Prompt.sha256, level: "chapter",
                                                                        expected: corpus.chapters.count, with_book: true)
        corpus.corpus_summaries.for_prompt(sha)
      end

      # Résumés des chunks macro (épisodes) de la version de corpus (prompt courant, sinon dernière série complète).
      def self.macro_summaries(corpus)
        sha = served_prompt_sha(corpus, Roman::Summaries::Prompt.macro_sha256, level: "macro",
                                                                              expected: corpus.chunks.macro.count)
        corpus.corpus_summaries.for_prompt(sha).macros
      end

      # Empreinte des résumés à servir. Un prompt corrigé ne doit pas priver de résumés les livres qui n'ont pas
      # encore été résumés à nouveau (insertion seule : les anciennes séries restent en base). Ordre de préférence :
      #  1. le prompt courant, si sa série est complète ;
      #  2. sinon la série complète la plus récente (re-résumé pas encore fait, ou en cours) ;
      #  3. sinon le prompt courant s'il a des lignes, ou à défaut la série la plus récente (corpus incomplet).
      # with_book : la série « chapitres » n'est complète qu'avec son synopsis.
      def self.served_prompt_sha(corpus, current, level:, expected:, with_book: false)
        stats = corpus.corpus_summaries.where(level: level).group(:prompt_sha256)
                      .pluck(:prompt_sha256, Arel.sql("COUNT(*)"), Arel.sql("MAX(id)"))
        return current if stats.empty?

        books = with_book ? corpus.corpus_summaries.book.distinct.pluck(:prompt_sha256) : nil
        complete = stats.select { |sha, count, _| count >= expected && (books.nil? || books.include?(sha)) }
        return current if complete.any? { |sha, _, _| sha == current }

        latest = ->(rows) { rows.max_by { |_, _, max_id| max_id }&.first }
        latest.call(complete) || (stats.any? { |sha, _, _| sha == current } ? current : latest.call(stats))
      end

      private

      def micro_chunks
        scope = Chunk.micro.where(corpus_version_id: @corpus.id)
        @allowed_chapter_ids ? scope.where(chapter_id: @allowed_chapter_ids) : scope
      end

      def vector_hits(vector)
        Chunk.transaction do
          Chunk.connection.execute("SET LOCAL hnsw.iterative_scan = relaxed_order")
          micro_chunks.nearest_neighbors(:embedding, vector,
                                         distance: "cosine").first(@settings.per_channel_limit).map(&:id)
        end
      end

      # Plein texte en OU sur les mots significatifs (rappel), classé par ts_rank_cd.
      def text_hits(text)
        words = TextNormalizer.normalize(text).split.select { |w| w.length >= 3 }.uniq
        return [] if words.empty?

        query = Chunk.sanitize_sql_array(["to_tsquery('public.french_unaccent', ?)", words.join(" | ")])
        micro_chunks.where("search_vector @@ #{query}").order(Arel.sql("ts_rank_cd(search_vector, #{query}) DESC"))
                    .limit(@settings.per_channel_limit).pluck(:id)
      end

      def graph_channel?(analysis, matches)
        return false if matches.empty? || @settings.graph_channel == "never"

        @settings.graph_channel == "always" || matches.size >= 2 || GRAPH_INTENTS.include?(analysis.intent) ||
          analysis.scope == :global
      end

      # Chunks des preuves des faits, puis chunks où les entités sont le plus mentionnées.
      def graph_chunk_ids(facts, entity_ids)
        evidence = facts.flat_map { |r| r.relation_evidences.map(&:chunk_id) }
        mentions = EntityMention.where(graph_version_id: @graph.id, entity_id: entity_ids)
        mentions = mentions.where(chunk_id: micro_chunks.select(:id)) if @allowed_chapter_ids
        mentions = mentions.group(:chunk_id).order(Arel.sql("count(*) DESC")).limit(@settings.per_channel_limit).pluck(:chunk_id)
        (evidence + mentions).uniq.first(@settings.per_channel_limit)
      end

      # RRF sur les micro-chunks : { micro_id => [score, { canal => rang }] }
      def fuse(active)
        k = @settings.rrf_k.to_f
        fused = Hash.new { |h, id| h[id] = [0.0, {}] }
        active.each do |channel, ids|
          ids.each_with_index do |id, index|
            fused[id][0] += 1.0 / (k + index + 1)
            fused[id][1][channel] = index + 1
          end
        end
        fused
      end

      def group_into_units(fused)
        return [] if fused.empty?

        parents = Chunk.where(id: fused.keys).pluck(:id, :parent_id).to_h
        groups = fused.group_by { |micro_id, _| parents[micro_id] || micro_id }
        mesos = Chunk.where(id: groups.keys).includes(:chapter, :parent).index_by(&:id)
        units = groups.map do |meso_id, members|
          sorted = members.sort_by { |_, (score, _)| -score }
          score = sorted.first(3).each_with_index.sum { |(_, (s, _)), i| s * UNIT_WEIGHTS[i] }
          ranks = sorted.each_with_object({}) do |(_, (_, r)), acc|
            r.each do |ch, rank|
              acc[ch] = [acc[ch], rank].compact.min
            end
          end
          Candidate.new(chunk: mesos[meso_id], channels: ranks, rrf_score: score.round(6),
                        micro_ids: sorted.map(&:first))
        end
        best = units.map(&:rrf_score).max
        units.each { |u| u.normalized_rrf = (u.rrf_score / best).round(4) }.sort_by { |u| -u.rrf_score }
      end

      # Épisodes (chunks macro) : parents des meilleures unités + vecteur sur les résumés macro (RRF).
      def rank_macros(units, question_vector)
        k = @settings.rrf_k.to_f
        rankings = [units.filter_map { |u| u.chunk.parent_id }.uniq.first(10)]
        summaries = self.class.macro_summaries(@corpus).where.not(embedding: nil)
        summaries = summaries.where(chunk_id: Chunk.where(chapter_id: @allowed_chapter_ids).select(:id)) if @allowed_chapter_ids
        rankings << summaries.nearest_neighbors(:embedding, question_vector, distance: "cosine").first(10).map(&:chunk_id) if summaries.exists?
        scores = Hash.new(0.0)
        rankings.each { |ids| ids.each_with_index { |id, i| scores[id] += 1.0 / (k + i + 1) } }
        scores.sort_by { |_, s| -s }.map(&:first)
      end

      def rank_chapters(units, question_vector, entity_ids)
        k = @settings.rrf_k.to_f
        rankings = [units.filter_map { |u| u.chunk.chapter_id }.uniq.first(10)]
        # Co-présence utile seulement pour 2 entités ou plus (un héros seul est présent partout).
        rankings << @navigator.chapter_ranks(entity_ids) if entity_ids.size >= 2
        summaries = self.class.chapter_summaries(@corpus).where(level: "chapter").where.not(embedding: nil)
        summaries = summaries.where(chapter_id: @allowed_chapter_ids) if @allowed_chapter_ids
        if summaries.exists?
          rankings << summaries.nearest_neighbors(:embedding, question_vector,
                                                  distance: "cosine").first(10).map(&:chapter_id)
        end
        scores = Hash.new(0.0)
        rankings.each { |ids| ids.each_with_index { |id, i| scores[id] += 1.0 / (k + i + 1) } }
        scores.sort_by { |_, s| -s }.map(&:first)
      end
    end
  end
end
