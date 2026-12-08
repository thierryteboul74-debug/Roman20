# WI-1b : la matière du registre des événements, rassemblée SANS appel IA à partir des données du pipeline
# (docs/NARRATIVE_BACKBONE_PHASE0.md § 3.1) :
#  - le synopsis et les résumés de chapitres (passe macro) ;
#  - les résumés d'épisodes (chunks macro) de chaque chapitre (passe épisodes) ;
#  - le texte des micro-chunks de chaque chapitre (passe preuves) ;
#  - les personnages du graphe, pour que le modèle écrive leurs noms comme le graphe.
# Le préambule (page de titre, sommaire) est exclu : il résume toute l'intrigue sans rien raconter ; le paratexte
# d'édition (notice de l'éditeur, copyright, guide de lecture) aussi : il ne raconte rien de l'histoire.
module Roman
  module Narrative
    class StoryMaterial
      Chapter = Struct.new(:id, :position, :title, :summary_id, :summary, :time_markers, :episodes, keyword_init: true)
      Episode = Struct.new(:index, :chunk_id, :summary_id, :summary, :time_markers, keyword_init: true)
      Passage = Struct.new(:chunk_id, :episode_chunk_id, :start_char, :content, keyword_init: true)

      attr_reader :graph, :corpus

      def initialize(graph, settings: RomanAi.config.narrative)
        @graph = graph
        @corpus = graph.corpus_version
        @settings = settings
      end

      def book_label
        book = @graph.book
        author = [book.author&.first_name, book.author&.last_name].compact_blank.join(" ")
        "« #{book.title} »#{" de #{author}" if author.present?}"
      end

      def synopsis
        @synopsis ||= Roman::Rag::Retriever.chapter_summaries(@corpus).book.pick(:content).to_s.squish
      end

      # Chapitres racontés (avec un résumé de chapitre ou d'épisode), dans l'ordre du récit.
      def chapters
        @chapters ||= begin
          summaries = Roman::Rag::Retriever.chapter_summaries(@corpus).chapters.index_by(&:chapter_id)
          episodes = episodes_by_chapter
          @corpus.chapters.order(:position).reject(&:outside_story?).filter_map do |chapter|
            summary = summaries[chapter.id]
            next if summary.nil? && episodes[chapter.id].blank?

            Chapter.new(id: chapter.id, position: chapter.position, title: chapter.title,
                        summary_id: summary&.id, summary: summary&.content.to_s.squish,
                        time_markers: markers(summary), episodes: episodes[chapter.id] || [])
          end
        end
      end

      def chapter_at(position) = chapters.find { |chapter| chapter.position == position }

      # Personnages du graphe (les plus cités d'abord) : [{ name:, aliases: [] }]
      def characters
        @characters ||= begin
          limits = ActiveSupport::OrderedOptions.new.merge!(min_mentions: @settings.profiles.min_mentions,
                                                            max_characters: @settings.events.max_characters)
          ProfileWriter.candidates(@graph, limits).map do |entity, _presence|
            aliases = entity.entity_aliases.reject(&:is_ambiguous).sort_by { |a| -a.mention_count }
                            .map(&:display_alias).reject { |a| a == entity.name }.first(4)
            { name: entity.name, aliases: aliases }
          end
        end
      end

      def characters_text
        characters.map do |c|
          c[:aliases].any? ? "- #{c[:name]} (aussi : #{c[:aliases].join(', ')})" : "- #{c[:name]}"
        end.join("\n")
      end

      # Texte du chapitre : ses micro-chunks dans l'ordre, avec l'épisode (chunk macro) qui contient chacun.
      def passages(chapter)
        Chunk.micro.where(corpus_version_id: @corpus.id, chapter_id: chapter.id).order(:start_char)
             .pluck(:id, :parent_id, :start_char, :content).map do |id, meso_id, start_char, content|
          Passage.new(chunk_id: id, episode_chunk_id: macro_of_meso[meso_id], start_char: start_char,
                      content: content)
        end
      end

      private

      def episodes_by_chapter
        Roman::Rag::Retriever.macro_summaries(@corpus).includes(:chunk).to_a
                             .select { |s| s.chunk.chapter_id }.group_by { |s| s.chunk.chapter_id }
                             .transform_values do |list|
          list.sort_by { |s| s.chunk.start_char }.each_with_index.map do |s, index|
            Episode.new(index: index + 1, chunk_id: s.chunk_id, summary_id: s.id, summary: s.content.to_s.squish,
                        time_markers: markers(s))
          end
        end
      end

      def macro_of_meso
        @macro_of_meso ||= Chunk.meso.where(corpus_version_id: @corpus.id).pluck(:id, :parent_id).to_h
      end

      def markers(summary)
        Array(summary&.structured.to_h["time_markers"]).map { |m| m.to_s.squish }.compact_blank.uniq
      end
    end
  end
end
