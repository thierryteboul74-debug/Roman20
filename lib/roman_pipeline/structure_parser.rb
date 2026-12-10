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
  #
  # /8 (paratexte d'édition, constaté sur Le Tour du monde, Alice, Wool) : `paratext: true` marque les sections
  # qui ne sont pas du texte de l'œuvre et ne sont ni chunkées, ni résumées, ni proposées au lecteur
  # (voir #paratext?). Les notes placées après la notice de l'éditeur restent indexées dans « Notes ».
  class StructureParser
    VERSION = "section-boundaries/8"
    PREAMBLE_TITLE = "Début de l'œuvre".freeze # Chapter::PREAMBLE_TITLE, sans dépendre de Rails

    ROMAN = /(?=[MDCLXVI])M{0,3}(?:CM|CD|D?C{0,3})(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})/
    ORDINALS = "PREMI[EÈeè]RE?|DEUXI[EÈeè]ME|TROISI[EÈeè]ME|QUATRI[EÈeè]ME|CINQUI[EÈeè]ME|SIXI[EÈeè]ME|SEPTI[EÈeè]ME|" \
               "HUITI[EÈeè]ME|NEUVI[EÈeè]ME|DIXI[EÈeè]ME|DERNI[EÈeè]RE?"

    # Nombres en toutes lettres des titres (« CHAPITRE TROIS », « BOOK FOUR », « LIVRE PREMIER ») et leur valeur.
    NUMBER_WORD_VALUES = {
      "premier" => 1, "un" => 1, "second" => 2, "deux" => 2, "trois" => 3, "quatre" => 4, "cinq" => 5, "six" => 6,
      "sept" => 7, "huit" => 8, "neuf" => 9, "dix" => 10, "onze" => 11, "douze" => 12, "treize" => 13,
      "quatorze" => 14, "quinze" => 15, "seize" => 16, "vingt" => 20,
      "one" => 1, "two" => 2, "three" => 3, "four" => 4, "five" => 5, "seven" => 7, "eight" => 8,
      "nine" => 9, "ten" => 10, "eleven" => 11, "twelve" => 12, "thirteen" => 13, "fourteen" => 14,
      "fifteen" => 15, "sixteen" => 16, "seventeen" => 17, "eighteen" => 18, "nineteen" => 19, "twenty" => 20
    }.freeze
    NUMBER_WORDS = NUMBER_WORD_VALUES.keys.sort_by { |word| -word.length }.join("|")
    # Chiffres romains formant un mot entier, jamais vide (ROMAN seul accepte la chaîne vide : « CHAPITRE DEUX » était
    # lu « CHAPITRE » + numéro vide + « DEUX », et « CHAPITRE TROIS » pas du tout).
    ROMAN_TOKEN = /(?=[MDCLXVI]+\b)#{ROMAN.source}(?<=[MDCLXVI])/
    # « Chapitre IV », « CHAPTER 12 », « CHAPITRE TROIS », « Chapitre 3 : Le départ ». Majuscule initiale obligatoire.
    CHAPTER_WORD = /\A(?:Chapitre|CHAPITRE|Chapter|CHAPTER)\s+
                    (?<number>\d{1,3}|(?i:#{NUMBER_WORDS})|#{ROMAN_TOKEN.source})\b(?<rest>.*)\z/x
    # « PREMIERE PARTIE », « PREMIER CHAPITRE »
    ORDINAL_PART = /\A(?:#{ORDINALS})\s+PARTIE\.?\s*\z/i
    ORDINAL_CHAPTER = /\A(?:#{ORDINALS})\s+CHAPITRE\.?\s*\z/i
    # « PARTIE I », « PARTIE 2 »
    # « PARTIE 2 », « Part 1 – Holston », « BOOK FOUR », « Book IV », « LIVRE PREMIER », « TOME II ».
    PART_NUMBER = /\A(?:Partie|PARTIE|Part|PART|Book|BOOK|Livre|LIVRE|Tome|TOME)\s+
                   (?:\d{1,3}|#{ROMAN.source}|(?i:#{NUMBER_WORDS}))\b\.?(?:\s*[–—:-]\s*\S.{0,60})?\s*\z/x
    CHAPTER_NUMBER_ONLY = /\A(?i:chapitre|chapter|chap\.?)\s+\d{1,3}\z/
    # Entrée de sommaire numérotée : « Chapter 3: Three Years Earlier », « 12. Le départ », « 82 ».
    NUMBERED_ENTRY = /\A(?:(?i:chapitre|chapter|chap\.?)\s+)?(?<number>\d{1,3})(?!\d)\s*[.:–—-]?\s*(?<rest>.*)\z/
    # Titre collé au texte en haut de page (« Prologue Aujourd’hui, la mer… » dans Prime Time).
    GLUED_NAMED = /\A(?<word>Prologue|PROLOGUE|[ÉE]pilogue|[ÉE]PILOGUE|Pr[ée]face|PR[ÉE]FACE|Introduction|INTRODUCTION|
                      Postface|POSTFACE)\s+(?=[\p{Lu}«"“—–-])/x
    # Notes de fin organisées par chapitre : leurs intertitres reprennent ceux du corps.
    NOTES_TITLE = /\A(?:notes|notes\s+et\s+r[ée]f[ée]rences|r[ée]f[ée]rences|sources|bibliograph(?:ie|y)|
                      endnotes)\s*:?\z/ix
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
    TOC_MIN_ENTRIES = 3         # titres consécutifs sans matière entre eux à partir desquels on a un sommaire
    TOC_GAP_MAX_CHARS = 300     # matière tolérée entre deux entrées (sous-entrées, numéros de page)
    TABLE_OF_CONTENTS_TITLE = "Table des matières".freeze
    TITLE_ONLY_MAX_CHARS = 250  # matière sous un titre en dessous de laquelle la section n'est qu'un titre
    OUTLINE_BONUS = 5           # à score égal, les signets du PDF l'emportent sur les heuristiques
    COARSE_PENALTY = 15         # découpage deux fois moins fin que l'autre candidat
    OUTLINE_MIN_ENTRIES = 3
    # Pièces liminaires des signets : jamais des chapitres (rejoignent le préambule).
    FRONT_MATTER = /\A(?:cover(?:\s+page)?|couverture|title\s+page|(?:page\s+(?:de\s+)?)?titre|half\s+title|copyright|
                     contents|table\s+of\s+contents|table\s+des\s+mati[èe]res|sommaire|dedication|d[ée]dicace|
                     about\s+the\s+(?:book|author)|ebook\s+information|also\s+by.*|by\s+.+|du\s+m[êe]me\s+auteur.*|
                     synopsis|epigraph|[ée]pigraphe|map|maps|cartes?)\s*\z/ix
    COVER = /\A(?:cover(?:\s+page)?|couverture)\z/i
    PART_LIKE = /\A(?:(?:#{ORDINALS})\s+PARTIE|(?i:partie|part|book|livre|tome)\s+\S+)/
    TOC_MIN_CONCORDANCE = 0.5 # part des entrées retrouvées dans le corps pour faire confiance au sommaire

    # Paratexte d'édition : tables (des matières, des illustrations) et notices de l'éditeur (édition numérique,
    # copyright, catalogue, guide de lecture). Jamais une dédicace, une préface, des notes ou des annexes.
    # Lettres accentuées dans les deux casses : avec /i, Onigmo ne replie pas « À » sur la classe [àa].
    TABLE_TITLE = /\A(?:contents|table\s+of\s+contents|sommaire|table\s+des\s+(?:mati[ÈEèe]res|illustrations))\s*:?\z/i
    EDITION_NOTICE = /\A(?:[ÀAàa]\s+propos\s+de\s+cette\s+[ÉEée]dition\b.*|copyright(?:\s+page)?|
                        mentions\s+l[ÉEée]gales|du\s+m[ÊEêe]me\s+auteur\b.*|also\s+by\b.*|
                        reading\s+group\s+(?:questions|guide)\b.*)\s*:?\z/ix
    PARATEXT_MAX_CHARS = 20_000 # au-delà, la section a sans doute avalé du texte dont le titre n'a pas été reconnu
    # Fin de phrase rédigée (« personne. », « Ombres. », « souviennent.) ») : un mot en minuscules suivi de sa
    # ponctuation finale, n'importe où dans la ligne (texte justifié et coupé : « cette grande per- / sonne. »).
    SENTENCE_END = /\p{Ll}{2}[.!?…]["»”)]?(?=\s|\z)/
    # Première note seule sur sa ligne (« {1} », « [1] ») : début des notes de l'édition après sa notice.
    FIRST_NOTE = /\A[{\[]1[}\]]\z/
    NOTES_SECTION_TITLE = "Notes".freeze

    def self.edition_matter_title?(title)
      title = title.to_s.strip
      title.match?(TABLE_TITLE) || title.match?(EDITION_NOTICE)
    end

    Line = Struct.new(:text, :start_char, :page_break_before, :page_break_after, keyword_init: true)

    def self.parse_document(text, pages, outline: nil)
      segment(text, pages, outline: outline)[:sections]
    end

    # Découpage retenu et sa source : signets du PDF (« outline ») ou heuristiques sur le texte (« text »).
    # Les deux candidats sont notés par StructureAudit ; les signets, source la plus fiable, gagnent à score
    # égal (bonus OUTLINE_BONUS), sauf s'ils sont bien plus grossiers que le texte (ex. parties seules).
    def self.segment(text, pages, outline: nil)
      parser = new(text, pages)
      heuristic = parser.sections
      from_outline = outline.to_a.any? ? parser.outline_sections(outline) : nil
      return { sections: heuristic, source: "text" } unless from_outline

      scores = { "text" => arbitration_score(heuristic, from_outline),
                 "outline" => arbitration_score(from_outline, heuristic) + OUTLINE_BONUS }
      source = scores["outline"] >= scores["text"] ? "outline" : "text"
      { sections: source == "outline" ? from_outline : heuristic, source: source }
    end

    def self.arbitration_score(sections, other)
      leaves = sections.count { |s| s[:kind] != :part }
      other_leaves = other.count { |s| s[:kind] != :part }
      score = StructureAudit.for_parser_sections(sections).score
      score -= COARSE_PENALTY if leaves < other_leaves * 0.5
      score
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
      headings = apply_table_of_contents_zones(detect_headings)
      headings = absorb_notes_subheadings(headings)
      headings = recover_from_table_of_contents(headings)
      assemble_sections(headings)
    end

    # Découpage d'après les signets du PDF, ou nil s'ils sont inutilisables (moins de 3 entrées de corps).
    def outline_sections(outline)
      headings = outline_headings(outline)
      return if headings.count { |h| h[:kind] == :chapter } < OUTLINE_MIN_ENTRIES

      assemble_sections(headings)
    end

    # Concordance entre le sommaire imprimé et les titres retenus dans le corps : [trouvées, attendues].
    attr_reader :table_of_contents_concordance

    private

    # Signets -> titres : niveau utile (le livre entier en racine est aplati), pièces liminaires écartées,
    # pages croissantes, position exacte du titre dans sa page (sinon début de page).
    def outline_headings(outline)
      entries = outline.select { |e| e.page&.between?(1, @pages.size) && !e.title.to_s.strip.empty? }
      top = entries.select { |e| e.depth.zero? }
      offset = top.size == 1 && top.first.children.positive? ? 1 : 0
      entries = entries.reject { |e| e.depth < offset || e.depth > offset + 1 || e.title.match?(COVER) }
      first_body = entries.index { |e| !e.title.match?(FRONT_MATTER) }
      return [] unless first_body

      headings = []
      last_page = 0
      last_line = -1
      nested_part_open = false
      entries.drop(first_body).each do |entry|
        next if entry.page < last_page

        line = locate_outline_title(entry, last_line)
        next unless line

        top_level = entry.depth == offset
        part = top_level && (entry.children.positive? || entry.title.match?(PART_LIKE))
        # Une entrée de premier niveau ferme une partie qui a ses propres sous-entrées (épilogue, annexes),
        # pas une partie « à plat » (« BOOK I » suivi des chapitres au même niveau).
        closes = !part && top_level && nested_part_open
        nested_part_open = entry.children.positive? if part
        nested_part_open = false if closes
        headings << { title: entry.title, kind: part ? :part : :chapter, index: line, closes_part: closes,
                      header_end_line: title_end_line(entry.title, line) }
        last_page = entry.page
        last_line = line
      end
      headings
    end

    # Ligne de la page de destination qui porte le titre (« I » pour « I La maison du miroir »).
    def locate_outline_title(entry, after_line)
      page = @pages[entry.page - 1]
      lines = @lines.each_index.select do |i|
        i > after_line && @lines[i].start_char >= page[:cleaned_start_char] &&
          @lines[i].start_char < [page[:cleaned_end_char], page[:cleaned_start_char] + 1].max && !@lines[i].text.empty?
      end
      return if lines.empty?

      title = normalize_title(entry.title)
      lines.first(40).find do |i|
        line = normalize_title(@lines[i].text)
        !line.empty? && (line == title || title.start_with?("#{line} ") || line.start_with?(title))
      end || lines.first
    end

    # Le titre des signets peut couvrir plusieurs lignes (« PREMIERE PARTIE » + « LES PSYCHOHISTORIENS »).
    def title_end_line(title, line)
      normalized = normalize_title(title)
      last = line
      following = next_nonempty(last)
      while following && following - line <= TITLE_LOOKAHEAD
        piece = normalize_title(@lines[following].text)
        break if piece.empty? || !normalized.include?(piece) || normalize_title(@lines[line].text).include?(piece)

        last = following
        following = next_nonempty(last)
      end
      last
    end

    # Passe 2 : tous les titres candidats, dans l'ordre du livre.
    def detect_headings
      headings = []
      skip_indices = Set.new
      @lines.each_index do |index|
        next if skip_indices.include?(index)

        heading = heading_at(index, skip_indices: skip_indices)
        headings << heading.merge(index: index) if heading
      end
      headings
    end

    # Notes de fin (Nexus) : après « Notes », les intertitres qui reprennent un titre du corps (« PROLOGUE »,
    # « CHAPTER 1: WHAT IS INFORMATION? ») regroupent des notes ; ils restent dans la section « Notes ».
    def absorb_notes_subheadings(headings)
      notes_pos = headings.index { |h| @lines[h[:index]].text.match?(NOTES_TITLE) }
      return headings unless notes_pos

      seen = headings[0...notes_pos].flat_map { |h| heading_identity(h) }.to_set
      kept = headings[0..notes_pos]
      absorbing = true
      headings.drop(notes_pos + 1).each do |heading|
        absorbing &&= heading[:kind] != :part && seen.intersect?(heading_identity(heading).to_set)
        kept << heading unless absorbing
      end
      kept
    end

    def heading_identity(heading)
      line = @lines[heading[:index]].text
      number = heading_number(line)
      number ? ["n#{number}"] : ["t#{normalize_title(line)}"]
    end

    # Une section réduite à son titre (« MAPS », « Notes » vide, titre isolé) ne devient pas un chapitre :
    # elle rejoint la section suivante, ou la précédente si elle est la première, la dernière ou suivie d'une partie.
    # Un chapitre très court mais rédigé (« XI Réveil… ») contient une phrase : il est conservé.
    def merge_title_only_headings(headings)
      result = []
      headings.each_with_index do |heading, pos|
        following = headings[pos + 1]
        if title_only?(heading, following)
          # En tête de livre (page de titre), la section rejoint le préambule plutôt que le premier chapitre.
          following[:index] = heading[:index] if result.any? && following && following[:kind] == :chapter
          next
        end
        result << heading
      end
      result
    end

    def title_only?(heading, following)
      return false unless heading[:kind] == :chapter
      return false if heading[:title].match?(CONTENTS_TITLE) || heading[:title] == TABLE_OF_CONTENTS_TITLE

      to = following ? following[:index] : @lines.size
      # Les lignes absorbées dans l'intitulé comptent : une phrase y révèle un texte (« Merci à tous. »).
      from = [heading[:index] + 1, heading[:header_end_line] + 1].min
      body = (from...to).map { |i| @lines[i].text }.reject(&:empty?)
      body.sum(&:length) < TITLE_ONLY_MAX_CHARS && body.none? { |line| prose_line?(line) }
    end

    # Passe 3 : sections délimitées par les titres retenus, hiérarchie Parties / Chapitres.
    def assemble_sections(headings)
      headings = split_edition_notes(merge_title_only_headings(headings.map(&:dup)))
      result = []
      current = { title: PREAMBLE_TITLE, kind: :chapter, header_end_line: -1, index: 0 }
      current_start_char = 0
      current_parent_index = nil
      active_part_index = nil

      headings.each do |heading|
        heading_start_char = @lines[heading[:index]].start_char
        section = build_section(
          current[:title], current_start_char, heading_start_char,
          kind: current[:kind], parent_index: current_parent_index,
          has_body: section_has_body?(current[:kind], current[:header_end_line], heading[:index]),
          paratext: paratext?(current, heading[:index])
        )
        if section
          result << section
          active_part_index = result.length - 1 if current[:kind] == :part
        end

        current = heading
        current_start_char = heading_start_char
        if heading[:kind] == :part || heading[:closes_part]
          active_part_index = nil
          current_parent_index = nil
        else
          current_parent_index = active_part_index
        end
      end

      final_section = build_section(
        current[:title], current_start_char, @text.length,
        kind: current[:kind], parent_index: current_parent_index,
        has_body: section_has_body?(current[:kind], current[:header_end_line], @lines.size),
        paratext: paratext?(current, @lines.size)
      )
      result << final_section if final_section
      result
    end

    # Paratexte d'édition : section qui n'est pas du texte de l'œuvre (ni chunks, ni graphe, ni résumé).
    #  - préambule ou table des matières SANS texte rédigé : page de titre et entrées du sommaire seules
    #    (Le Tour du monde : ses intitulés racontent toute l'intrigue). Une dédicace, une épigraphe, un avis au
    #    lecteur gardent le préambule dans l'œuvre (Le Petit Prince, Tolkien, Les Arcanes du chaos) ;
    #  - notice de l'éditeur (« À propos de cette édition électronique », « Copyright », « Du même auteur »…).
    # Au-delà de PARATEXT_MAX_CHARS, la section a sans doute avalé du texte dont le titre n'a pas été reconnu :
    # elle reste dans l'œuvre.
    def paratext?(heading, next_heading_line)
      return false unless heading[:kind] == :chapter

      title = heading[:title].to_s.strip
      lines = (heading[:index]...next_heading_line).map { |i| @lines[i].text }.reject(&:empty?)
      return false if lines.sum(&:length) > PARATEXT_MAX_CHARS

      if title == PREAMBLE_TITLE || title.match?(TABLE_TITLE)
        !written_text?(lines)
      else
        title.match?(EDITION_NOTICE)
      end
    end

    # Au moins une phrase rédigée, hors lignes de sommaire (points de suite) : dédicace, épigraphe, avis…
    def written_text?(lines)
      lines.grep_v(TABLE_OF_CONTENTS_LINE).any? { |line| line.match?(SENTENCE_END) }
    end

    # Notes de l'édition placées après sa notice (Alice : « À propos de cette édition électronique », puis {1},
    # {2}…) : elles éclairent le texte et restent indexées, dans une section « Notes » distincte de la notice.
    def split_edition_notes(headings)
      headings.each_with_index.flat_map do |heading, pos|
        next [heading] unless heading[:kind] == :chapter && heading[:title].to_s.strip.match?(EDITION_NOTICE)

        to = pos + 1 < headings.size ? headings[pos + 1][:index] : @lines.size
        first_note = ((heading[:header_end_line] + 1)...to).find { |i| @lines[i].text.match?(FIRST_NOTE) }
        next [heading] unless first_note

        [heading, { title: NOTES_SECTION_TITLE, kind: :chapter, index: first_note, header_end_line: first_note - 1,
                    closes_part: true }]
      end
    end

    # Sommaire découpé en chapitres (Wool, The Two Towers, Prime Time…) : une suite d'au moins
    # TOC_MIN_ENTRIES titres consécutifs sans matière narrative entre eux est un sommaire, quel que soit
    # le format de ses entrées et qu'il soit en tête ou en fin de livre. Ses entrées ne sont pas des
    # chapitres : la zone rejoint la section qui la précède (préambule, « Contents »), ou forme une
    # section « Table des matières » si elle suit un chapitre (sommaire placé en fin de livre).
    # La dernière entrée n'est écartée que si son écart est vide lui aussi, ou si elle réapparaît plus loin
    # (Wool : « Chapter 82 » est suivi des pages liminaires, puis du vrai « 82 »).
    def apply_table_of_contents_zones(headings)
      @table_of_contents_zones = []
      return headings if headings.size < TOC_MIN_ENTRIES

      excluded = Set.new
      renamed = {}
      run = []
      flush = lambda do
        if run.count { |pos| headings[pos][:kind] == :chapter } >= TOC_MIN_ENTRIES
          zone = run.dup
          last = zone.last
          unless empty_gap?(headings, last) || last_table_of_contents_entry?(headings, zone)
            zone.pop
            # Le corps commence : les titres de partie en haut de page qui le précèdent sont à lui (« BOOK THREE »).
            zone.pop while zone.any? && headings[zone.last][:kind] == :part && starts_page?(headings[zone.last][:index])
          end
          entries = zone.count { |pos| !headings[pos][:title].match?(CONTENTS_TITLE) }
          mark_table_of_contents(headings, zone, excluded, renamed) if entries >= TOC_MIN_ENTRIES
        end
        run.clear
      end

      headings.each_index do |pos|
        run << pos
        flush.call unless empty_gap?(headings, pos)
      end
      flush.call

      headings.each_with_index.filter_map do |heading, pos|
        next if excluded.include?(pos)

        renamed.key?(pos) ? heading.merge(renamed[pos]) : heading
      end
    end

    def mark_table_of_contents(headings, zone, excluded, renamed)
      first = zone.first
      title_pos = first.positive? && headings[first - 1][:title].match?(CONTENTS_TITLE) ? first - 1 : nil
      entries = zone.dup
      contents_heading = zone.find { |pos| headings[pos][:title].match?(CONTENTS_TITLE) }
      entries.delete(contents_heading) if contents_heading
      @table_of_contents_zones << entries.map { |pos| headings[pos] }

      if title_pos || contents_heading || preamble_only_before?(headings, first)
        # La zone rejoint le titre « Contents » qui la porte, ou le préambule en tête de livre.
        excluded.merge(entries)
      else
        excluded.merge(entries.drop(1))
        renamed[entries.first] = { title: TABLE_OF_CONTENTS_TITLE, kind: :chapter, closes_part: true }
      end
    end

    def preamble_only_before?(headings, pos)
      headings[0...pos].none?
    end

    # Pas de matière narrative entre ce titre et le suivant (lignes de sommaire, sous-entrées courtes).
    def empty_gap?(headings, pos)
      from = headings[pos][:header_end_line] + 1
      to = pos + 1 < headings.size ? headings[pos + 1][:index] : @lines.size
      # Les lignes déjà reconnues comme sommaire (points de suite, entrées « Chapitre N ») ne comptent pas.
      lines = (from...to).reject { |i| @table_of_contents_indices.include?(i) }.map { |i| @lines[i].text }
                         .reject { |line| line.empty? || line.match?(TABLE_OF_CONTENTS_LINE) }
      lines.sum(&:length) < TOC_GAP_MAX_CHARS && lines.none? { |line| prose_line?(line) }
    end

    # Fin de phrase de récit (minuscules et ponctuation finale) : jamais dans un sommaire.
    def prose_line?(line)
      line.match?(/[.!?…»"”]\z/) && line.match?(/\p{Ll}{2}/) && !line.match?(TABLE_OF_CONTENTS_LINE)
    end

    # Le sommaire comme guide : chaque entrée doit avoir son titre dans le corps, dans l'ordre. Une entrée
    # sans titre correspondant parmi ceux déjà reconnus est recherchée dans le corps (ligne isolée égale à son
    # numéro nu, à « Chapitre N », ou à son intitulé normalisé, sur une ou deux lignes) ; trouvée, elle
    # devient un titre. Mesure au passage la concordance sommaire / corps.
    def recover_from_table_of_contents(headings)
      toc_lines = Set.new(@table_of_contents_zones.flatten.map { |e| e[:index] })
      body = headings.reject { |h| toc_lines.include?(h[:index]) || h[:title] == TABLE_OF_CONTENTS_TITLE }
      recovered = []
      found = 0
      expected = 0

      @table_of_contents_zones.each do |zone|
        entries = zone.reject { |e| e[:title].match?(CONTENTS_TITLE) || e[:kind] == :part }
        expected += entries.size
        # Sommaire en tête : le corps le suit ; sommaire en fin de livre : le corps le précède.
        at_end = zone.first[:index] > @lines.size / 2
        cursor = at_end ? -1 : zone.last[:index]
        limit = at_end ? zone.first[:index] : @lines.size

        entries.each do |entry|
          keys = entry_keys(entry[:title])
          match = body.find { |h| h[:index] > cursor && h[:index] < limit && heading_keys(h).intersect?(keys) }
          line = match ? match[:index] : find_entry_line(keys, cursor, limit, toc_lines)
          next unless line

          unless match
            recovered << { title: @lines[line].text, kind: :chapter, header_end_line: line, closes_part: false,
                           index: line }
          end
          cursor = line
          found += 1
        end
      end

      @table_of_contents_concordance = [found, expected]
      # Concordance trop faible : le sommaire ne décrit pas ce corps, les lignes trouvées sont du bruit.
      return headings if recovered.empty? || found < expected * TOC_MIN_CONCORDANCE

      (headings + recovered.uniq { |h| h[:index] }).sort_by { |h| h[:index] }
    end

    def heading_keys(heading)
      entry_keys(heading[:title]) | entry_keys(@lines[heading[:index]].text)
    end

    # Clés d'une entrée : « n12 » pour son numéro, « t… » pour son intitulé normalisé (sans numéro de page).
    def entry_keys(title)
      text = title.to_s.strip
      # Numéro de page final (« SHELOB’S LAIR 226 »), mais pas celui de « Chapter 1 ».
      text = text.sub(/(?:\s*\.{2,}\s*|\s+)\d{1,4}\z/, "") unless text.match?(CHAPTER_NUMBER_ONLY)
      keys = []
      if (match = text.match(NUMBERED_ENTRY))
        keys << "n#{match[:number].to_i}"
        text = match[:rest]
      end
      normalized = normalize_title(text)
      keys << "t#{normalized}" if normalized.length >= 4
      keys
    end

    def normalize_title(text)
      text.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "").downcase.gsub(/[^\p{L}\p{N}]+/, " ").strip
    end

    def find_entry_line(keys, cursor, limit, toc_lines)
      ((cursor + 1)...limit).find do |i|
        # Un chapitre retrouvé commence une page (les appels de note « 1 » isolés sont dans la page).
        next false if toc_lines.include?(i) || @lines[i].text.empty? || !starts_page?(i)

        candidates = [@lines[i].text]
        following = next_nonempty(i)
        candidates << "#{@lines[i].text} #{@lines[following].text}" if following
        candidates.any? { |text| line_keys(text).intersect?(keys) }
      end
    end

    def starts_page?(index)
      index.downto(0).each do |i|
        return true if @lines[i].page_break_before && (i == index || @lines[i...index].all? { |l| l.text.empty? })
        return false unless @lines[i].text.empty? || i == index
      end
      true
    end

    # Une ligne du corps n'est un titre que si elle est courte : numéro nu, « Chapitre N », ou intitulé.
    def line_keys(text)
      return [] if text.length > TITLE_MAX_LENGTH || prose_line?(text)

      if text.match?(/\A(?:(?i:chapitre|chapter)\s+)?\d{1,3}\z/)
        ["n#{text[/\d+/].to_i}"]
      else
        normalized = normalize_title(text)
        normalized.length >= 4 ? ["t#{normalized}"] : []
      end
    end

    # Dernière entrée suivie de matière (pages liminaires après le sommaire) : elle appartient au sommaire
    # si elle prolonge la numérotation des entrées précédentes (Wool : 81 puis 82 ; mais pas Two Towers :
    # « CHAPTER 10 » puis le vrai « Chapter 1 »), ou, sans numéro, si sa ligne réapparaît plus loin (« INDEX »).
    def last_table_of_contents_entry?(headings, zone)
      last = zone.last
      # Un titre en haut de page suivi de récit est le début du corps (Nexus : le vrai « Prologue »).
      return false if starts_page?(headings[last][:index])

      number = heading_number(headings[last][:title])
      if number
        previous = zone[0...-1].reverse_each.lazy.filter_map { |pos| heading_number(headings[pos][:title]) }.first
        return !previous.nil? && number == previous + 1
      end

      line = @lines[headings[last][:index]].text
      headings.drop(last + 1).any? { |h| @lines[h[:index]].text.casecmp?(line) }
    end

    # Numéro arabe d'un titre (« Chapter 82: Weeks Later », « CHAPITRE 3 », « 82 »), ou nil.
    def heading_number(title)
      match = title.to_s.strip.match(/\A(?:(?i:chapitre|chapter|chap\.?)\s+)?(\d{1,3})\b/)
      match && match[1].to_i
    end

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

          value = number_value(match[:number])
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

        # « Chapter 1 » puis « THE DEPARTURE OF BOROMIR » : l'intitulé en majuscules complète le titre.
        sub = match[:rest].strip.empty? ? subtitle_after(index) : nil
        sub = nil unless sub && all_caps_heading?(sub[:text])
        sub[:consumed_indices].each { |i| skip_indices << i } if sub
        { title: [line, sub&.dig(:text)].compact.join(" — "), kind: :chapter,
          header_end_line: sub ? sub[:end_line] : index, closes_part: false }
      elsif (match = line.match(GLUED_NAMED)) && starts_page?(index) && line.length > TITLE_MAX_LENGTH / 2
        { title: match[:word], kind: :chapter, header_end_line: index - 1,
          closes_part: match[:word].match?(CLOSING_NAMED) }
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

    # Valeur d'un numéro de titre : « 12 », « XII » ou « douze ».
    def number_value(token)
      return token.to_i if token.match?(/\A\d+\z/)

      NUMBER_WORD_VALUES.fetch(token.downcase) { roman_value(token) }
    end

    def build_section(title, start_char, end_char, kind:, parent_index:, has_body:, paratext: false)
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
        paratext: paratext,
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
