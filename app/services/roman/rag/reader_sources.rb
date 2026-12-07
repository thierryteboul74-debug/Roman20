# Sources d'une réponse du chat, présentées au lecteur comme des références dans le livre (« Sources » sous
# la réponse). Aucune donnée technique : ni score, ni rang, ni canal de recherche (CLAUDE.md 2.2).
# Ordre : celui du contexte transmis au modèle (Answerer#sections) — synopsis [R], résumés de chapitres [C],
# résumés d'épisodes [M], extraits [S], faits [F] — et, dans chaque section, l'ordre de transmission (rang).
# Réponse limitée par un marque-page : la citation d'un fait est prise avant le marque-page (pas de spoiler).
module Roman
  module Rag
    class ReaderSources
      Group = Struct.new(:title, :items, keyword_init: true)
      # kind : :book, :chapter, :episode, :passage, :fact
      # title : où dans le livre (« Chapitre III · p. 12–14 », « Deuxième partie ») ; le type est donné par la
      # section (Résumés, Extraits) ; tag : précision éventuelle (« Épisode ») ; location : lieu d'une citation
      Item = Struct.new(:kind, :title, :tag, :location, :text, :quote, keyword_init: true)

      SECTION_ORDER = { "R" => 0, "C" => 1, "M" => 2, "S" => 3, "F" => 4 }.freeze
      GROUPS = { overview: "Résumés", passages: "Extraits du livre", facts: "Faits établis" }.freeze
      ROMAN = /\A[IVXLCDM]+\z/i

      def initialize(message)
        @message = message
        @reading_limit = message.persona.to_h["reading_limit_chapter"]
      end

      def call
        items = sources.map { |source| item(source) }.compact
        [[:overview, %i[book chapter episode]], [:passages, %i[passage]], [:facts, %i[fact]]].filter_map do |key, kinds|
          list = items.select { |item| kinds.include?(item.kind) }
          Group.new(title: GROUPS.fetch(key), items: list) if list.any?
        end
      end

      def any? = MessageSource.exists?(message_id: @message.id)

      private

      def sources
        MessageSource.where(message_id: @message.id)
                     .includes(chunk: :chapter, corpus_summary: [:chapter, { chunk: :chapter }],
                               relation: [:subject_entity, :object_entity, :predicate, { relation_evidences: { chunk: :chapter } }])
                     .sort_by { |source| [SECTION_ORDER.fetch(section(source), 9), source.rank] }
      end

      # Section du prompt : lettre de l'étiquette (S2, C12, M3, R, F1), sinon déduite du type
      def section(source)
        label = source.channels.to_h["label"].to_s[0]
        return label if SECTION_ORDER.key?(label)

        { "chunk" => "S", "relation" => "F" }.fetch(source.source_type) do
          { "book" => "R", "macro" => "M" }.fetch(source.corpus_summary&.level, "C")
        end
      end

      def item(source)
        case source.source_type
        when "chunk" then passage(source.chunk)
        when "summary" then summary(source.corpus_summary)
        when "relation" then fact(source.relation)
        end
      end

      def passage(chunk)
        return unless chunk

        Item.new(kind: :passage, title: location(chunk.chapter, chunk) || "Extrait", text: chunk.content.to_s.strip)
      end

      def summary(summary)
        return unless summary

        case summary.level
        when "book"
          Item.new(kind: :book, title: "Le livre entier", text: summary.content)
        when "macro"
          Item.new(kind: :episode, title: location(summary.chunk&.chapter, summary.chunk) || "Épisode", tag: "Épisode",
                   text: summary.content)
        else
          Item.new(kind: :chapter, title: location(summary.chapter) || "Chapitre", text: summary.content)
        end
      end

      def fact(relation)
        return unless relation

        evidence = evidences(relation).first
        Item.new(kind: :fact,
                 title: "#{relation.subject_entity.name} — #{relation.predicate.label} — #{relation.object_entity.name}",
                 location: evidence && location(evidence.chunk&.chapter, evidence.chunk), quote: evidence&.quote)
      end

      # Preuves citables : avant le marque-page si la réponse en avait un
      def evidences(relation)
        list = relation.relation_evidences.sort_by { |e| e.chunk&.start_char.to_i }
        return list unless @reading_limit

        list.select do |e|
          chapter = e.chunk&.chapter
          chapter && !chapter.preamble? && chapter.position <= @reading_limit
        end
      end

      # « Chapitre III · p. 12–14 »
      def location(chapter, chunk = nil)
        parts = [chapter && self.class.chapter_name(chapter.title)]
        pages = chunk && [chunk.page_start, chunk.page_end].compact.uniq
        parts << (pages.size > 1 ? "p. #{pages.join('–')}" : "p. #{pages.first}") if pages.present?
        parts.compact.join(" · ").presence
      end

      # Nom lisible d'un chapitre, quel que soit le format du livre :
      #  « I » → « Chapitre I » ; « DEUXIÈME PARTIE. » → « Deuxième partie » ;
      #  « CHAPITRE II.........8 » → « Chapitre II » (points de conduite et numéro de page de la table retirés).
      def self.chapter_name(title)
        name = title.to_s.sub(/(\.{2,}|…).*\z/, "").sub(/[.\s]+\z/, "").squish
        return if name.empty?
        return "Chapitre #{name.upcase}" if name.match?(ROMAN) || name.match?(/\A\d+\z/)

        if name == name.upcase && name.match?(/\p{L}/)
          name = name.split.map { |word| word.match?(ROMAN) ? word : word.downcase }.join(" ")
        end
        name = name.sub(/\A\p{Ll}/, &:upcase)
        name.match?(/\A(chapitre|partie|livre|tome|préface|prologue|épilogue|avant-propos|introduction|conclusion|début|\p{L}+ème partie|premi[eè]re partie)/i) ? name : "Chapitre #{name}"
      end
    end
  end
end
