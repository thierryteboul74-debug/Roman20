# Les grands moments d'un registre d'événements (WI-1b), dans l'ordre de l'histoire : ce que le What If propose
# de faire varier (Roman::Narrative::BranchPass) et le contexte de ses scénarios (Roman::WhatIf::Arc).
# Événements d'importance 5 et décisions d'importance 4 (le modèle sous-estime les décisions : le pari de Fogg est
# noté 4) ; registre peu fourni : toute l'importance 4. Deux moments voisins qui disent la même chose n'en font qu'un.
# Pur Ruby, aucun appel IA ; les événements reçus sont déjà filtrés (canon, marque-page) et triés par story_order.
module Roman
  module Narrative
    module MajorEvents
      MAJOR = 5
      MIN_EVENTS = 12
      STOP_WORDS = %w[avec dans pour sans après avant leur leurs ses son sur une des les qui que est sont].freeze

      module_function

      def call(events)
        majors = events.select { |e| e.importance >= MAJOR || (e.importance == MAJOR - 1 && e.event_type == "decision") }
        majors = events.select { |e| e.importance >= MAJOR - 1 } if majors.size < MIN_EVENTS
        merge_duplicates(majors)
      end

      # Même chapitre ou chapitres consécutifs, titres proches : on garde le plus important, à égalité la décision.
      def merge_duplicates(events)
        common = frequent_words(events)
        events.each_with_object([]) do |event, kept|
          previous = kept.last
          if previous && (event.chapter.position - previous.chapter.position).abs <= 1 &&
             similar?(words(previous, common), words(event, common))
            kept[-1] = [previous, event].max_by { |e| [e.importance, e.event_type == "decision" ? 1 : 0, -e.story_order] }
          else
            kept << event
          end
        end
      end

      def words(event, common)
        event.title.downcase.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").scan(/[a-z]{4,}/)
             .reject { |w| STOP_WORDS.include?(w) }.map { |w| w[0, 5] }.uniq - common
      end

      # Mots présents dans plus d'un quart des titres (le héros, son domestique) : ils ne distinguent rien.
      def frequent_words(events)
        counts = events.flat_map { |e| words(e, []) }.tally
        counts.select { |_, n| n > events.size / 4 }.keys
      end

      # « XI Où Phileas Fogg achète… » -> « Chapitre XI » ; « CHAPITRE DEUX — L'OMBRE… » -> « Chapitre deux » ;
      # sinon le titre du chapitre.
      def chapter_label(chapter)
        title = chapter.title.to_s.squish
        numeral = title[/\A(?:chapitre\s+)?([IVXLC]+|\d+)\b/i, 1]
        return "Chapitre #{numeral.upcase}" if numeral

        word = title[/\Achapitre\s+([[:alpha:]-]+)/i, 1]
        word ? "Chapitre #{word.downcase}" : title
      end

      # Pour le lecteur : le chapitre précédé de sa partie quand la numérotation repart à chaque partie
      # (« Livre II · Chapitre trois »). Les parties sont des intertitres frères des chapitres (« LIVRE I »).
      # Le prompt des embranchements (BranchPass) garde chapter_label, pour ne pas invalider son cache.
      def reader_chapter_label(chapter)
        label = chapter_label(chapter)
        part = part_of(chapter)
        part ? "#{part} · #{label}" : label
      end

      PART_TITLE = /\A(?:(?:livre|partie|tome)\s+[[:alnum:]]+|[[:alpha:]]+\s+partie)\z/i

      def part_of(chapter)
        @parts ||= {}
        siblings = @parts[chapter.corpus_version_id] ||=
          Chapter.where(corpus_version_id: chapter.corpus_version_id).order(:position).pluck(:position, :title)
        part_heading(chapter.position, siblings)
      end

      # siblings : [[position, titre], ...] des sections du corpus. La dernière partie ouverte avant le chapitre.
      def part_heading(position, siblings)
        heading = siblings.select { |pos, title| pos < position && title.to_s.squish.match?(PART_TITLE) }.max_by(&:first)&.last
        heading && heading.squish.split.map { |w| w.match?(/\A[IVXLC]+\z/i) ? w.upcase : w.downcase }.join(" ").sub(/\A./, &:upcase)
      end

      def similar?(a, b)
        return false if a.empty? || b.empty?

        (a & b).size.fdiv([a.size, b.size].min) >= 0.5
      end
    end
  end
end
