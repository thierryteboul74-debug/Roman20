module RomanPipeline
  # Découpe le texte nettoyé en sections (parties, chapitres, pièces liminaires et finales).
  #
  # /4 (détection globale du pattern du livre + hiérarchie Parties / Chapitres) :
  #  - numéros de chapitres arabes nus (« 1 », « 2 », …, « 85 ») et romains nus (« I », « II », …)
  #    validés globalement par isolement typographique et continuité de séquence (tolère la reprise à 1
  #    après une partie et un numéro manquant isolé, mais rejette les nombres ou lettres isolés en prose
  #    comme « M » dans « A & M » ou « 200 » / « 4 » / « 100 ») ;
  #  - en-têtes intercalaires récurrents (ex. « BLOG DE KAMEL NASIR. » + « EXTRAIT 2. ») détectés par
  #    répétition structurelle dans le livre ;
  #  - sous-titres multi-lignes en majuscules (« TROISIÈME PARTIE » + « L’EMPIRE / DU CHAOS »,
  #    « PROLOGUE » + « EXTRAIT DU BLOG / DE KAMEL NASIR, / 12 SEPTEMBRE. ») ;
  #  - distinction explicite `kind: :part` vs `kind: :chapter`, `parent_index`, et `has_body` pour ne pas
  #    chunker les séparateurs de partie sans matière narrative propre.
  class StructureParser
    VERSION = "section-boundaries/5"

    ROMAN = /(?=[MDCLXVI])M{0,3}(?:CM|CD|D?C{0,3})(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})/
    ORDINALS = "PREMI[EÈeè]RE?|DEUXI[EÈeè]ME|TROISI[EÈeè]ME|QUATRI[EÈeè]ME|CINQUI[EÈeè]ME|SIXI[EÈeè]ME|SEPTI[EÈeè]ME|" \
               "HUITI[EÈeè]ME|NEUVI[EÈeè]ME|DIXI[EÈeè]ME|DERNI[EÈeè]RE?"

    # « Chapitre IV », « CHAPTER 12 », « Chapitre 3 : Le départ ». Majuscule initiale obligatoire.
    CHAPTER_WORD = /\A(?:Chapitre|CHAPITRE|Chapter|CHAPTER)\s+(?<number>\d{1,3}|#{ROMAN.source})\b(?<rest>.*)\z/
    # « PREMIERE PARTIE », « PREMIER CHAPITRE »
    ORDINAL_PART = /\A(?:#{ORDINALS})\s+PARTIE\.?\s*\z/i
    ORDINAL_CHAPTER = /\A(?:#{ORDINALS})\s+CHAPITRE\.?\s*\z/i
    # « PARTIE I », « PARTIE 2 »
    PART_NUMBER = /\APARTIE\s+(?:\d{1,3}|#{ROMAN.source})\.?\s*\z/i
    # Numéro romain ou arabe nu seul sur une ligne (« XII », « 14 »)
    ROMAN_ALONE = /\A#{ROMAN.source}\z/
    ARABIC_ALONE = /\A\d{1,3}\z/
    # Numéro seul suivi d'un point (« 1. », « IV. ») : titre seulement si un intitulé suit.
    NUMBERED = /\A(?:(?<arabic>\d{1,3})|(?<roman>#{ROMAN.source}))\.\z/
    NAMED = /\A(?:prologue|pr[ÉEée]face|avant-propos|introduction|[ÉEée]pilogue|postface|conclusion|remerciements|
               chronologie|cartes|notes|bibliographie|annexes?|glossaire|index|sommaire|
               contents|table\s+of\s+contents|table\s+des\s+(?:mati[ÈEèe]res|illustrations|cartes))\s*:?\z/ix
    CONTENTS_TITLE = /\A(?:contents|table\s+of\s+contents|sommaire|table\s+des\s+mati[ÈEèe]res)\s*:?\z/i
    # Pièces finales qui ferment la partie en cours et se rattachent au livre entier.
    CLOSING_NAMED = /\A(?:[ÉEée]pilogue|postface|conclusion|remerciements|chronologie|cartes|notes|
                       bibliographie|annexes?|glossaire|index|table\s+des\s+illustrations)\s*:?\z/ix
    # Sommaire : « CHAPITRE II.................... »
    TABLE_OF_CONTENTS_LINE = /(?:\.\s?){4,}|…{2,}/

    TITLE_MAX_LENGTH = 90
    TITLE_LOOKAHEAD = 6 # lignes (vides comprises) entre le numéro et son intitulé
    RECURRING_MIN_OCCURRENCES = 3

    Line = Struct.new(:text, :start_char, :page_break_before, :page_break_after, keyword_init: true)

    def self.parse_document(text, pages)
      new(text, pages).sections
    end

    def initialize(text, pages)
      @text = text
      @pages = pages
      @lines = pages.flat_map do |page|
        offset = page.fetch(:cleaned_start_char)
        raw_lines = page.fetch(:cleaned_text).each_line.to_a
        raw_lines.each_with_index.map do |line, line_idx|
          Line.new(
            text: line.strip,
            start_char: offset,
            page_break_before: line_idx.zero?,
            page_break_after: line_idx == raw_lines.length - 1
          ).tap { offset += line.length }
        end
      end
      @last_number = { arabic: 0, roman: 0 }
      analyze_structure
    end

    def sections
      result = []
      current_title = "Début de l'œuvre"
      current_kind = :chapter
      current_start_char = 0
      current_header_end_line = -1
      current_parent_index = nil
      active_part_index = nil
      skip_indices = Set.new

      @lines.each_index do |index|
        next if skip_indices.include?(index)

        heading = heading_at(index, skip_indices: skip_indices)
        next unless heading

        heading_start_char = @lines[index].start_char
        section = build_section(
          current_title,
          current_start_char,
          heading_start_char,
          kind: current_kind,
          parent_index: current_parent_index,
          has_body: section_has_body?(current_kind, current_header_end_line, index)
        )
        if section
          result << section
          active_part_index = result.length - 1 if current_kind == :part
        end

        current_title = heading[:title]
        current_kind = heading[:kind]
        current_start_char = heading_start_char
        current_header_end_line = heading[:header_end_line]
        if current_kind == :part || heading[:closes_part]
          active_part_index = nil
          current_parent_index = nil
        else
          current_parent_index = active_part_index
        end
      end

      final_section = build_section(
        current_title,
        current_start_char,
        @text.length,
        kind: current_kind,
        parent_index: current_parent_index,
        has_body: section_has_body?(current_kind, current_header_end_line, @lines.size)
      )
      result << final_section if final_section
      result
    end

    private

    # Passe 1 : détecte les frontières de parties, valide les séquences de numéros nus
    # et repère les en-têtes intercalaires récurrents propres au livre.
    def analyze_structure
      @part_indices = Set.new
      arabic_candidates = []
      roman_candidates = []

      @lines.each_with_index do |entry, index|
        line = entry.text
        next if line.empty? || line.match?(TABLE_OF_CONTENTS_LINE)

        if (line.match?(ORDINAL_PART) || line.match?(PART_NUMBER)) && heading_boundary?(index)
          @part_indices << index
        elsif line.match?(ARABIC_ALONE) && heading_boundary?(index)
          value = line.to_i
          arabic_candidates << [index, value] if value.positive?
        elsif line.match?(ROMAN_ALONE) && heading_boundary?(index)
          value = roman_value(line)
          roman_candidates << [index, value] if value.positive?
        end
      end

      @valid_arabic_indices = select_bare_sequence(arabic_candidates, require_multi: true)
      @valid_roman_indices = select_bare_sequence(roman_candidates, require_multi: false)
      @recurring_headers = detect_recurring_headers
      @has_arabic_chapters = @valid_arabic_indices.any? || arabic_numbered_present?
      @table_of_contents_indices = detect_table_of_contents_headings
    end

    # Les entrées d'un sommaire peuvent être extraites sans points de suite. Ignore-les
    # uniquement lorsqu'un titre explicite précède une séquence de chapitres qui recommence.
    def detect_table_of_contents_headings
      indices = Set.new
      @lines.each_with_index do |entry, marker_index|
        next unless entry.text.match?(CONTENTS_TITLE) && break_before?(marker_index)

        seen_numbers = Set.new
        max_number = 0
        toc_indices = []
        body_start = nil

        ((marker_index + 1)...@lines.size).each do |index|
          match = @lines[index].text.match(CHAPTER_WORD)
          next unless match && chapter_rest?(match[:rest])

          number = match[:number]
          value = number.match?(/\A\d+\z/) ? number.to_i : roman_value(number)
          next unless value.positive?

          if seen_numbers.include?(value) && value <= max_number && seen_numbers.size >= 2
            body_start = index
            break
          end

          seen_numbers << value
          max_number = [max_number, value].max
          toc_indices << index
        end

        next unless body_start

        indices << marker_index
        indices.merge(toc_indices)
      end
      indices
    end

    def arabic_numbered_present?
      @lines.any? { |entry| (m = entry.text.match(NUMBERED)) && m[:arabic] }
    end

    # Valide une suite croissante de numéros nus (1, 2, 3...) :
    # - accepte la reprise à 1 après une PARTIE ;
    # - tolère un numéro manquant isolé (ex. 65 -> 67) si le suivant (68) confirme la suite ;
    # - rejette les nombres/lettres hors séquence (ex. « M » = 1000, « 200 », « 4 », « 100 »).
    def select_bare_sequence(candidates, require_multi:)
      accepted = Set.new
      last_value = 0
      last_index = -1

      candidates.each_with_index do |(index, value), pos|
        if value == 1 && (last_value.zero? || part_between?(last_index, index))
          next if last_value.zero? && !sequence_confirmed?(candidates, pos, require_multi: require_multi)

          accepted << index
          last_value = 1
          last_index = index
        elsif last_value.positive? && (
          value == last_value + 1 ||
          (value == last_value + 2 && recovery_confirmed?(candidates, pos, value, last_value + 1))
        )
          accepted << index
          last_value = value
          last_index = index
        end
      end

      accepted
    end

    def part_between?(from_index, to_index)
      @part_indices.any? { |p| p > from_index && p < to_index }
    end

    def sequence_confirmed?(candidates, pos, require_multi:)
      return false if require_multi && candidates.length < 2

      future = candidates[(pos + 1)..(pos + 5)].to_a
      return true if !require_multi && candidates.length == 1

      future.any? { |_, v| [2, 3].include?(v) }
    end

    def recovery_confirmed?(candidates, pos, recovered_value, missing_value)
      candidates[(pos + 1)..(pos + 4)].to_a.each do |_, v|
        return false if v == missing_value
        return true if v == recovered_value + 1
      end
      false
    end

    # Repère les en-têtes courts en majuscules répétés >= 3 fois (ex. « BLOG DE KAMEL NASIR. »).
    def detect_recurring_headers
      candidates = Hash.new { |h, k| h[k] = [] }

      @lines.each_with_index do |entry, index|
        line = entry.text
        next unless recurring_header_candidate?(line, index)

        candidates[line] << index
      end

      candidates.select { |_, idxs| idxs.size >= RECURRING_MIN_OCCURRENCES }.keys.to_set
    end

    def recurring_header_candidate?(line, index)
      return false if line.empty? || line.length > 60 || line.match?(TABLE_OF_CONTENTS_LINE)
      return false unless isolated_line?(index)
      return false if fixed_heading_line?(line)
      return false unless all_caps_heading?(line)
      return false if line.match?(/[?!…]\z/)

      line.scan(/\p{Lu}/).size >= 3
    end

    def fixed_heading_line?(line)
      line.match?(NUMBERED) || line.match?(NAMED) || line.match?(CHAPTER_WORD) ||
        line.match?(ORDINAL_PART) || line.match?(ORDINAL_CHAPTER) || line.match?(PART_NUMBER) ||
        line.match?(ROMAN_ALONE) || line.match?(ARABIC_ALONE)
    end

    def break_before?(index)
      index.zero? || @lines[index - 1].text.empty? || @lines[index].page_break_before
    end

    def break_after?(index)
      index == @lines.size - 1 || @lines[index + 1].text.empty? || @lines[index].page_break_after
    end

    def isolated_line?(index)
      break_before?(index) && break_after?(index)
    end

    # Ligne précédée d'une coupure et soit suivie d'une coupure, soit suivie d'un titre de chapitre en majuscules.
    def heading_boundary?(index)
      return false unless break_before?(index)
      return true if break_after?(index)

      next_line = @lines[index + 1]&.text.to_s
      !next_line.empty? && all_caps_heading?(next_line) && next_line.length <= TITLE_MAX_LENGTH &&
        break_after?(index + 1)
    end

    # Titre de la section qui commence à cette ligne, ou nil.
    def heading_at(index, skip_indices:)
      line = @lines[index].text
      return if line.empty? || line.match?(TABLE_OF_CONTENTS_LINE) || @table_of_contents_indices.include?(index)

      if (match = line.match(NUMBERED))
        numbered_heading(index, match)
      elsif line.match?(NAMED) && line.match?(/\A\p{Lu}/)
        sub = subtitle_after(index, absorb_recurring: true)
        sub[:consumed_indices].each { |i| skip_indices << i } if sub
        title = [line.delete_suffix(":").strip, sub&.dig(:text)].compact.join(" — ")
        { title: title, kind: :chapter, header_end_line: sub ? sub[:end_line] : index,
          closes_part: line.match?(CLOSING_NAMED) }
      elsif @part_indices.include?(index)
        sub = subtitle_after(index)
        title = [line.delete_suffix(".").strip, sub&.dig(:text)].compact.join(" — ")
        { title: title, kind: :part, header_end_line: sub ? sub[:end_line] : index, closes_part: false }
      elsif @recurring_headers.include?(line)
        sub = subtitle_after(index)
        title = [line, sub&.dig(:text)].compact.join(" — ")
        { title: title, kind: :chapter, header_end_line: sub ? sub[:end_line] : index, closes_part: false }
      elsif (match = line.match(CHAPTER_WORD))
        return unless chapter_rest?(match[:rest])

        { title: line, kind: :chapter, header_end_line: index, closes_part: false }
      elsif line.match?(ORDINAL_CHAPTER) && heading_boundary?(index)
        { title: line.delete_suffix(".").strip, kind: :chapter, header_end_line: index, closes_part: false }
      elsif @valid_roman_indices.include?(index) || @valid_arabic_indices.include?(index)
        { title: line, kind: :chapter, header_end_line: index, closes_part: false }
      end
    end

    # « 1. » ou « IV. » : titre si la numérotation se suit et qu'un intitulé suit.
    def numbered_heading(index, match)
      kind = match[:arabic] ? :arabic : :roman
      number = match[:arabic] ? match[:arabic].to_i : roman_value(match[:roman])
      return unless number == @last_number[kind] + 1 || number == 1

      sub = subtitle_after(index)
      return unless sub

      @last_number[kind] = number
      section_kind = kind == :roman && @has_arabic_chapters ? :part : :chapter
      { title: "#{match[0]} #{sub[:text]}", kind: section_kind, header_end_line: sub[:end_line], closes_part: false }
    end

    # Ce qui suit « Chapitre 16 » : rien, un séparateur (« : Le départ »), ou un intitulé court.
    def chapter_rest?(rest)
      rest = rest.strip
      rest.empty? || rest.match?(/\A[.:–—-]/) || (rest.length <= 50 && rest.match?(/\A\p{Lu}/))
    end

    # Intitulé placé sous un numéro, une partie ou un titre nommé :
    # - première ligne non vide formant un paragraphe court commençant par une majuscule (ou « / " / chiffre) ;
    # - prolongée si la ligne suivante commence par une minuscule, ou si l'intitulé est tout en majuscules et
    #   que les lignes suivantes courtes sont aussi tout en majuscules (sans empiéter sur un autre titre).
    def subtitle_after(index, absorb_recurring: false)
      first = ((index + 1)..[index + TITLE_LOOKAHEAD, @lines.size - 1].min).find { |i| !@lines[i].text.empty? }
      return unless first && subtitle_line?(first, absorb_recurring: absorb_recurring) &&
                    @lines[first].text.match?(/\A[\p{Lu}«"“\d]/)

      parts = [@lines[first].text]
      consumed = [first]
      last_line = first
      caps_mode = all_caps_heading?(parts.first)

      following = next_nonempty(first)
      while following
        next_text = @lines[following].text
        break if parts.last.match?(/[.!?]\z/) && !caps_mode

        lowercase_continuation = !caps_mode && subtitle_line?(following, absorb_recurring: absorb_recurring) &&
                                 next_text.match?(/\A\p{Ll}/)
        caps_continuation = caps_mode && !parts.last.match?(/[.!?]\z/) &&
                            subtitle_line?(following, absorb_recurring: absorb_recurring) &&
                            all_caps_heading?(next_text)

        break unless lowercase_continuation || caps_continuation
        break if (parts.join(" ").length + 1 + next_text.length) > TITLE_MAX_LENGTH

        parts << next_text
        consumed << following
        last_line = following
        following = next_nonempty(following)
      end

      title = parts.join(" ")
      return if title.length > TITLE_MAX_LENGTH

      { text: title, end_line: last_line, consumed_indices: consumed }
    end

    # Ligne courte formant un paragraphe à elle seule (ou un bloc tout en majuscules collé à la suite du titre).
    def subtitle_line?(index, absorb_recurring: false)
      line = @lines[index].text
      return false if line.length > TITLE_MAX_LENGTH || line.match?(TABLE_OF_CONTENTS_LINE)
      return false if !absorb_recurring && @recurring_headers.include?(line)
      return false if fixed_heading_line?(line) || @part_indices.include?(index) ||
                      @valid_arabic_indices.include?(index) || @valid_roman_indices.include?(index)

      following = @lines[index + 1]
      return true if following.nil? || following.text.empty? || @lines[index].page_break_after

      all_caps_heading?(line) && all_caps_heading?(following.text) && following.text.length <= TITLE_MAX_LENGTH
    end

    def all_caps_heading?(line)
      line.match?(/\p{Lu}/) && !line.match?(/\p{Ll}/)
    end

    def next_nonempty(index)
      ((index + 1)..[index + TITLE_LOOKAHEAD, @lines.size - 1].min).find { |i| !@lines[i].text.empty? }
    end

    def section_has_body?(kind, header_end_line, next_heading_line)
      return true unless kind == :part

      ((header_end_line + 1)...next_heading_line).any? { |i| !@lines[i].text.strip.empty? }
    end

    def roman_value(roman)
      values = { "I" => 1, "V" => 5, "X" => 10, "L" => 50, "C" => 100, "D" => 500, "M" => 1000 }
      digits = roman.chars.map { |c| values.fetch(c) }
      digits.each_with_index.sum { |value, i| digits[i + 1].to_i > value ? -value : value }
    end

    def build_section(title, start_char, end_char, kind:, parent_index:, has_body:)
      return if start_char >= end_char

      section_text = @text[start_char...end_char]
      return if section_text.nil? || section_text.strip.empty?

      source_pages = @pages.select do |page|
        start_char < page[:cleaned_end_char] && end_char > page[:cleaned_start_char]
      end

      {
        title: title,
        kind: kind,
        parent_index: parent_index,
        has_body: has_body,
        text: section_text,
        canonical_start_char: start_char,
        canonical_end_char: end_char,
        page_start: source_pages.first&.fetch(:page),
        page_end: source_pages.last&.fetch(:page),
        pages_content: source_pages.map { |page| { page: page[:page], text: page[:cleaned_text] } }
      }
    end
  end
end
