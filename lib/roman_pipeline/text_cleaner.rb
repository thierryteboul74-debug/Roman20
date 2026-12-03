module RomanPipeline
  class TextCleaner
    # /4 (Roman 2.0, étape 5) : suppression des filigranes de site (ex. « OceanofPDF.com »).
    VERSION = "conservative-page-cleaning/4"
    # Ligne réduite à un nom de domaine ou à une adresse web (filigrane de site de téléchargement).
    WATERMARK_LINE_PATTERN = %r{\A(?:https?://)?(?:www\.)?[\p{L}\d-]+(?:\.[\p{L}\d-]+)*\.(?:com|net|org|fr|info|io|to|ru|co)/?\z}i
    WATERMARK_MIN_PAGES = 3 # une ligne de domaine présente sur au moins 3 pages est un filigrane
    HEADER_LINE_PATTERN = /\A[\p{L}\d][\p{L}\d \t.'’'-]*[–-][\p{L}\d][\p{L}\d \t.'’'-]*\z/
    PAGE_NUMBER_LINE_PATTERN = /\A[–-]?[ \t]*\d{1,4}[ \t]*[–-]?\z/
    LEXICAL_HYPHEN_SUFFIXES = %w[
      atomique champ ce ci cinq dedans dessus dessous disant elle elles en être
      heure huit il ils là midi même mêmes moi nous on opération parleur père pères
      roi satellites secret t trois toi vous dix
    ].freeze
    TYPOGRAPHIC_HYPHENATION_REPAIRS = {
      ["extraor", "dinaire"].freeze => "extraordinaire"
    }.freeze

    def self.clean_pages(pages)
      watermarks = watermark_lines(pages)
      pages = pages.map { |page| page.merge(text: remove_lines(page[:text], watermarks)) } if watermarks.any?
      top_lines = pages.map { |page| first_nonempty_line(page[:text]) }.compact
      repeated_headers = top_lines.tally.filter_map do |line, count|
        line if count > 1 && HEADER_LINE_PATTERN.match?(line)
      end

      pages.map do |page|
        first_content_line = first_content_line(page[:text], repeated_headers)
        {
          page: page[:page],
          text: clean(page[:text], header_lines: repeated_headers),
          paragraph_start: first_content_line&.match?(/\A[ \t]{2,}\S/)
        }
      end
    end

    def self.clean(text, header_lines: [])
      text = normalize_text(text)
      lines = text.split("\n", -1)
      header_index = lines.index { |line| !line.strip.empty? }
      lines.delete_at(header_index) if header_index && header_lines.include?(lines[header_index].strip)
      footer_index = lines.rindex { |line| !line.strip.empty? }
      lines.delete_at(footer_index) if footer_index && PAGE_NUMBER_LINE_PATTERN.match?(lines[footer_index].strip)

      text = repair_line_end_hyphenation(lines.join("\n"))
      text.gsub(/[ \t]+/, " ").gsub(/\n{3,}/, "\n\n").strip.encode(Encoding::UTF_8)
    end

    # Lignes de domaine répétées sur plusieurs pages (filigranes), à retirer partout dans la page.
    def self.watermark_lines(pages)
      pages.flat_map { |page| normalize_text(page[:text]).each_line.map(&:strip).uniq }
           .select { |line| WATERMARK_LINE_PATTERN.match?(line) }
           .tally.filter_map { |line, count| line if count >= WATERMARK_MIN_PAGES }
    end

    def self.remove_lines(text, lines)
      normalize_text(text).split("\n", -1).reject { |line| lines.include?(line.strip) }.join("\n")
    end
    private_class_method :remove_lines

    def self.normalize_text(text)
      text.to_s.encode("UTF-8", invalid: :replace, undef: :replace)
        .tr("\u00A0", " ")
        .gsub("\r\n", "\n")
    end
    private_class_method :normalize_text

    def self.first_nonempty_line(text)
      normalize_text(text).each_line.map(&:strip).find { |line| !line.empty? }
    end
    private_class_method :first_nonempty_line

    def self.first_content_line(text, header_lines)
      normalize_text(text).each_line.find do |line|
        stripped = line.strip
        !stripped.empty? &&
          !header_lines.include?(stripped)
      end
    end
    private_class_method :first_content_line

    def self.repair_line_end_hyphenation(text)
      text.gsub(/([\p{L}]+(?:-[\p{L}]+)*)-\n([\p{Ll}][\p{L}]*)/) do
        prefix = Regexp.last_match(1)
        suffix = Regexp.last_match(2)

        # Le texte extrait ne permet pas de distinguer tous les traits d'union ambigus.
        repaired_word = TYPOGRAPHIC_HYPHENATION_REPAIRS[[prefix.downcase, suffix.downcase]]
        lexical_suffix = LEXICAL_HYPHEN_SUFFIXES.include?(suffix.downcase)

        if repaired_word && !lexical_suffix
          prefix.match?(/\A\p{Lu}/) ? repaired_word.capitalize : repaired_word
        elsif lexical_suffix
          "#{prefix}-#{suffix}"
        else
          "#{prefix}-\n#{suffix}"
        end
      end
    end
    private_class_method :repair_line_end_hyphenation
  end
end

