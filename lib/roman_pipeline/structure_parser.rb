module RomanPipeline
  class StructureParser
    VERSION = "section-boundaries/2"

    # Patterns de détection des titres de chapitres (par ordre de priorité)
    PATTERNS = [
      # "Chapitre IV", "Chapter 12"
      /^\s*(chapitre|chapter)\s+([0-9IVXLCDM]+)\b.*$/i,
      # "PREMIERE PARTIE", "DEUXIÈME PARTIE", "TROISIÈME PARTIE"...
      /^\s*(PREMI[EÈ]RE|DEUXI[EÈ]ME|TROISI[EÈ]ME|QUATRI[EÈ]ME|CINQUI[EÈ]ME|SIXI[EÈ]ME|SEPTI[EÈ]ME|HUITI[EÈ]ME|NEUVI[EÈ]ME|DIXI[EÈ]ME)\s+PARTIE\s*$/i,
      # "PARTIE I", "PARTIE 2"
      /^\s*PARTIE\s+([0-9IVXLCDM]+)\s*$/i,
      # Numéro romain seul sur une ligne (notation standard jusqu'à MMMCMXCIX)
      /^\s*(?=[MDCLXVI])M{0,3}(?:CM|CD|D?C{0,3})(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})\s*$/
    ]

    def self.parse(pages)
      sections = []

      current = {
        title: "Début de l'œuvre",
        page_start: pages.first ? pages.first[:page] : 1,
        page_end: pages.first ? pages.first[:page] : 1,
        text: "",
        pages_content: [] # Conserve chaque fragment avec son numéro de page exact
      }

      pages.each do |page|
        page_num = page[:page]
        page_lines = []
        page_fragment_start = true

        page[:text].each_line do |line|
          stripped = line.strip

          if PATTERNS.any? { |pat| stripped.match?(pat) }
            # Sauvegarder le contenu de la page courante accumulé jusqu'ici
            unless page_lines.empty?
              frag = page_lines.join
              append_page_fragment(
                current,
                page_num,
                frag,
                paragraph_start: page_fragment_start && page[:paragraph_start]
              )
              page_fragment_start = false
              page_lines = []
            end

            # Sauvegarder le chapitre précédent
            unless current[:text].strip.empty?
              sections << current
            end

            # Démarrer un nouveau chapitre
            current = {
              title: stripped,
              page_start: page_num,
              page_end: page_num,
              text: "",
              pages_content: []
            }
          else
            page_lines << line
            current[:page_end] = page_num
          end
        end

        unless page_lines.empty?
          frag = page_lines.join
          append_page_fragment(
            current,
            page_num,
            frag,
            paragraph_start: page_fragment_start && page[:paragraph_start]
          )
        end
      end

      # Sauvegarde du dernier chapitre
      unless current[:text].strip.empty?
        sections << current
      end

      sections
    end

    def self.parse_document(text, pages)
      sections = []
      current_title = "Début de l'œuvre"
      current_start_char = 0

      pages.each do |page|
        local_char_offset = 0
        page.fetch(:cleaned_text).each_line do |line|
          title = line.strip
          if PATTERNS.any? { |pattern| title.match?(pattern) }
            heading_start_char = page.fetch(:cleaned_start_char) + local_char_offset
            section = build_document_section(text, pages, current_title, current_start_char, heading_start_char)
            sections << section if section
            current_title = title
            current_start_char = heading_start_char
          end
          local_char_offset += line.length
        end
      end

      final_section = build_document_section(text, pages, current_title, current_start_char, text.length)
      sections << final_section if final_section
      sections
    end

    def self.append_page_fragment(section, page_num, fragment, paragraph_start:)
      previous_page = section[:pages_content].last&.dig(:page)
      if previous_page && previous_page != page_num && !section[:text].empty?
        separator = paragraph_start ? "\n\n" : " "
        section[:text] = "#{section[:text].rstrip}#{separator}#{fragment.lstrip}"
      else
        section[:text] << fragment
      end

      section[:pages_content] << { page: page_num, text: fragment }
    end
    private_class_method :append_page_fragment

    def self.build_document_section(text, pages, title, start_char, end_char)
      return if start_char >= end_char

      section_text = text[start_char...end_char]
      return if section_text.nil? || section_text.strip.empty?

      source_pages = pages.select do |page|
        start_char < page[:cleaned_end_char] && end_char > page[:cleaned_start_char]
      end

      {
        title: title,
        text: section_text,
        canonical_start_char: start_char,
        canonical_end_char: end_char,
        page_start: source_pages.first&.fetch(:page),
        page_end: source_pages.last&.fetch(:page),
        pages_content: source_pages.map { |page| { page: page[:page], text: page[:cleaned_text] } }
      }
    end
    private_class_method :build_document_section
  end
end

