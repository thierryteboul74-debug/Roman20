# Ce que le pipeline sait d'un personnage, rassemblé SANS appel IA : la matière, et la seule, de sa fiche
# (Roman::Narrative::ProfileWriter). Trois sources, toutes produites par le pipeline :
#  1. son rôle dans le synopsis du livre (pas son évolution : elle raconte la fin) ;
#  2. ses relations les plus sûres dans le graphe, avec leur citation exacte et le chapitre de la preuve (prise
#     dans le récit : le préambule, sommaire compris, annonce la suite sans être daté) ;
#  3. les phrases des résumés de chapitres (puis d'épisodes, pour un personnage secondaire) qui le nomment,
#     celles dont il est le sujet d'abord, présentées dans l'ordre du récit.
# Chaque élément porte le numéro de son chapitre ([ch. N]) : le modèle indique ceux qu'il utilise, ce qui donne
# le chapitre au-delà duquel la fiche dévoilerait la suite (anti-spoiler du marque-page).
module Roman
  module Narrative
    class CharacterContext
      Result = Struct.new(:prompt, :chapters, :sources, keyword_init: true)
      MIN_CHAPTER_EXCERPTS = 6 # en dessous, on complète avec les résumés d'épisodes

      def initialize(graph, settings: RomanAi.config.narrative.profiles)
        @graph = graph
        @settings = settings
        corpus = graph.corpus_version
        summaries = Roman::Rag::Retriever.chapter_summaries(corpus)
        @synopsis = summaries.book.pick(:structured).to_h
        @chapter_lines = summaries.chapters.includes(:chapter).reject { |s| s.chapter&.outside_story? }
                                  .sort_by { |s| s.chapter.position }.flat_map { |s| lines(s.chapter, s.content) }
        @macro_lines = Roman::Rag::Retriever.macro_summaries(corpus).includes(chunk: :chapter).to_a
                                            .reject { |s| s.chunk.chapter.nil? || s.chunk.chapter.outside_story? }
                                            .sort_by { |s| s.chunk.start_char }.flat_map do |s|
          lines(s.chunk.chapter,
                s.content)
        end
      end

      # presence : { mentions:, first:, last: } (positions de chapitres). nil si rien de parlant.
      def for(entity, presence)
        matcher = EntityMatcher.for_entity(entity)
        excerpts = excerpts(matcher)
        relations = relations(entity)
        role = synopsis_role(matcher)
        return if excerpts.empty? && relations.empty?

        Result.new(prompt: prompt(entity, presence, role, relations, excerpts),
                   chapters: (excerpts.pluck(:position) + relations.pluck(:position)).compact.uniq.sort,
                   sources: { synopsis_role: role.present?, relation_ids: relations.pluck(:id),
                              excerpt_chapters: excerpts.pluck(:position).uniq.sort })
      end

      private

      def lines(chapter, content)
        EntityPortrait.sentences(content).map { |text| { position: chapter.position, text: text } }
      end

      def synopsis_role(matcher)
        character = Array(@synopsis["characters"]).find do |c|
          c.is_a?(Hash) && c["name"].present? && matcher.needles.any? do |n|
            matcher.padded(c["name"]).include?(" #{n} ")
          end
        end
        character && character["role"].presence
      end

      # Phrases centrées sur le personnage (sujet > nom complet > alias), puis remises dans l'ordre du récit.
      def excerpts(matcher)
        chosen = best(@chapter_lines, matcher, @settings.max_excerpts)
        if chosen.size < MIN_CHAPTER_EXCERPTS
          extra = best(@macro_lines, matcher, @settings.max_excerpts - chosen.size)
          chosen += extra.reject { |line| chosen.any? { |c| c[:text] == line[:text] } }
        end
        chosen.sort_by { |line| line[:order] }
      end

      def best(lines, matcher, limit)
        lines.each_with_index.filter_map do |line, order|
          rank = matcher.rank(line[:text])
          line.merge(rank: rank, order: order) if rank
        end.sort_by { |line| [line[:rank], line[:order]] }.first(limit)
      end

      def relations(entity)
        Relation.where(graph_version_id: @graph.id)
                .where("subject_entity_id = :id OR object_entity_id = :id", id: entity.id)
                .where(confidence_score: RomanAi.config.retrieval.quality.min_fact_confidence..)
                .includes(:predicate, :subject_entity, :object_entity, relation_evidences: { chunk: :chapter })
                .order(confidence_score: :desc).limit(@settings.max_relations * 3).filter_map do |relation|
          # Preuve dans le récit seulement : le préambule (titre, sommaire…) n'est pas daté et annonce la suite.
          evidence = relation.relation_evidences.reject { |e| e.chunk.chapter.nil? || e.chunk.chapter.outside_story? }
                             .min_by { |e| e.chunk.start_char }
          next unless evidence

          { id: relation.id, position: evidence.chunk.chapter.position,
            text: "#{relation.subject_entity.name} — #{relation.predicate.label} → #{relation.object_entity.name} " \
                  ": « #{evidence.quote.squish.truncate(220)} »" }
        end.first(@settings.max_relations)
      end

      def prompt(entity, presence, role, relations, excerpts)
        book = @graph.book
        author = [book.author&.first_name, book.author&.last_name].compact_blank.join(" ")
        aliases = entity.entity_aliases.reject(&:is_ambiguous).sort_by { |a| -a.mention_count }
                        .map(&:display_alias).reject { |a| a == entity.name }.first(6)
        tag = ->(item) { item[:position] ? "[ch. #{item[:position]}] " : "" }
        [
          "Livre : « #{book.title} »#{" de #{author}" if author.present?}",
          "Personnage : #{entity.name}",
          ("Autres désignations dans le texte : #{aliases.join(', ')}" if aliases.any?),
          ("Rôle donné par le synopsis du livre : #{role}" if role),
          "Présence : #{presence[:mentions]} mentions, du chapitre #{presence[:first]} au chapitre #{presence[:last]}.",
          (if relations.any?
             "\nRelations établies dans le texte :\n#{relations.map do |r|
               "- #{tag.call(r)}#{r[:text]}"
             end.join("\n")}"
           end),
          (if excerpts.any?
             "\nExtraits des résumés du livre, dans l'ordre du récit :\n#{excerpts.map do |e|
               "- #{tag.call(e)}#{e[:text]}"
             end.join("\n")}"
           end)
        ].compact.join("\n")
      end
    end
  end
end
