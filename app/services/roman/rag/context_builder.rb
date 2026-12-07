# Assemble le contexte du chatbot selon le PROFIL de la question (étape 4.5) :
#   local        : passages méso précis + résumés des 2 chapitres les plus pertinents ;
#   causal       : idem, la meilleure unité élargie au passage macro (causes et conséquences) ;
#   interpretive : synopsis + résumés des chapitres choisis (recherche, graphe) + passages ;
#   global       : synopsis + TOUS les résumés de chapitres dans l'ordre + itinéraire du graphe + passages.
# Toutes les sections sont présentées dans l'ORDRE DU RÉCIT (position dans le texte).
# Contrôle qualité : seuls les passages jugés pertinents (retrieval.quality) entrent dans le contexte.
# Point de vue (Perspective) : avec un marque-page, ni synopsis ni résumé au-delà du chapitre lu ; un personnage
# n'a ni synopsis ni résumés de chapitres (vue omnisciente), et seulement les épisodes où il apparaît.
module Roman
  module Rag
    class ContextBuilder
      Context = Struct.new(:profile, :passages, :summaries, :macro_summaries, :synopsis, :facts, :timeline, :itinerary,
                           :max_output_tokens, keyword_init: true)
      ITINERARY_WORDS = /voyage|itinéraire|étape|trajet|transport|parcours|tour du monde|de \p{Lu}[\p{L}-]+ à \p{Lu}/i

      def self.profile_for(analysis)
        return :global if analysis.scope == :global
        return :interpretive if analysis.intent == :interpretation
        return :causal if %i[causality explanation].include?(analysis.intent)

        :local
      end

      # Passage assez pertinent pour être transmis : note du reclassement IA si elle existe, sinon score RRF.
      def self.relevant?(unit, quality = Retriever.quality)
        return unit.rerank_score >= quality.min_rerank.to_f if unit.rerank_score

        unit.normalized_rrf.to_f >= quality.min_rrf_without_rerank.to_f
      end

      def initialize(retrieval, ranked, perspective: Perspective.new)
        @retrieval = retrieval
        @ranked = ranked
        @perspective = perspective
        @profile = self.class.profile_for(retrieval.analysis)
        @settings = RomanAi.config.retrieval.profiles[@profile]
        @corpus = retrieval.navigator.graph.corpus_version
        @allowed_chapter_ids = perspective.allowed_chapter_ids(@corpus)
      end

      def call
        chosen = passages
        Context.new(profile: @profile, passages: chosen, summaries: chapter_summaries, synopsis: synopsis,
                    macro_summaries: macro_summaries(chosen),
                    facts: @retrieval.facts, timeline: @retrieval.navigator.timeline(@retrieval.entity_ids),
                    itinerary: itinerary, max_output_tokens: @settings.max_output_tokens)
      end

      private

      # Unités méso retenues ; les `macro_top` premières sont élargies à leur passage macro (sans doublon).
      def passages
        chosen = @ranked.select { |unit| self.class.relevant?(unit) }.first(@settings.passages)
        seen = Set.new
        list = chosen.each_with_index.filter_map do |unit, i|
          chunk = i < @settings.macro_top && unit.chunk.parent ? unit.chunk.parent : unit.chunk
          next if seen.include?(chunk.id) || (chunk.level == "meso" && seen.include?(chunk.parent_id))

          seen << chunk.id
          [chunk, unit]
        end
        list.sort_by { |chunk, _| chunk.start_char }
      end

      def summary_set = Retriever.chapter_summaries(@corpus)

      def chapter_summaries
        return [] if @perspective.character?

        all = summary_set.chapters.includes(:chapter)
        all = all.where(chapter_id: @allowed_chapter_ids) if @allowed_chapter_ids
        if @settings.chapter_summaries.zero?
          leaf = all.joins(:chapter).where.not(chapters: { kind: "part" })
          return (leaf.presence || all).to_a
        end

        ids = @retrieval.chapter_ids.first(@settings.chapter_summaries)
        all.where(chapter_id: ids).to_a
      end

      # Résumés d'épisodes (macro) les plus pertinents, dans l'ordre du récit, hors macros déjà donnés en entier.
      def macro_summaries(chosen)
        count = @settings.macro_summaries.to_i
        return [] if count.zero?

        full = chosen.select { |chunk, _| chunk.level == "macro" }.map { |chunk, _| chunk.id }
        ids = (@retrieval.macro_ids - full).first(count)
        scope = Retriever.macro_summaries(@corpus).where(chunk_id: ids).where.not(embedding: nil)
        scope = scope.where(chunk_id: Chunk.where(chapter_id: @allowed_chapter_ids).select(:id)) if @allowed_chapter_ids
        scope = scope.where(chunk_id: character_macro_ids) if @perspective.character?
        scope.includes(chunk: :chapter).sort_by { |s| s.chunk.start_char }
      end

      # Épisodes (macro) contenant un passage où le personnage est mentionné : micro → méso → macro
      def character_macro_ids
        micro = EntityMention.where(graph_version_id: @retrieval.navigator.graph.id, entity_id: @perspective.entity.id)
                             .select(:chunk_id)
        Chunk.where(id: Chunk.where(id: micro).select(:parent_id)).select(:parent_id)
      end

      # Le synopsis couvre tout le livre : jamais avec un marque-page, ni pour un personnage ; toujours pour
      # l'Auteur (le recul sur son œuvre, quelle que soit la question).
      def synopsis
        return if @perspective.limited? || @perspective.character?
        return summary_set.book.first if @perspective.author?

        @settings.synopsis ? summary_set.book.first : nil
      end

      def itinerary
        return [] unless @profile == :global && @retrieval.analysis.original.match?(ITINERARY_WORDS)

        characters = Entity.where(id: @retrieval.entity_ids, entity_type: "character").pluck(:id)
        subject = characters.first || @retrieval.navigator.protagonist_id
        subject ? @retrieval.navigator.itinerary(subject) : []
      end
    end
  end
end
