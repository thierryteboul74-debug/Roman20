require "pdf-reader"

# Roman 2.0 : identité PROVISOIRE d'un livre, lue dans son PDF au moment de l'import (gratuit, local,
# aucun appel réseau). Trois indices sont croisés, car aucun n'est fiable seul :
#   - la page de titre (premières pages, avant la table des matières ou le premier chapitre) ;
#   - les métadonnées du PDF (souvent approximatives : « 80 jours », « coté », « - Illustré par… ») ;
#   - le nom du fichier (souvent bruité : « _OceanofPDF.com_…_French_Edition_-_Dumas »).
# Les titres candidats sont classés ; Roman::Catalog::OpenLibrary confirme ensuite le bon.
module Roman
  module Catalog
    class PdfIdentity
      class Unreadable < StandardError; end

      Identity = Struct.new(:title, :author, :pages, :language, :candidates, :title_page_text, keyword_init: true) do
        def to_metadata
          { "candidates" => candidates, "author_hint" => author, "language" => language,
            "title_page_text" => title_page_text }
        end
      end

      TITLE_PAGES = 4       # pages examinées pour trouver la page de titre
      SAMPLE_PAGES = 8      # pages lues pour détecter la langue
      MAX_CANDIDATES = 5
      MAX_LINE = 90

      # Fin de la page de titre : table des matières, premier chapitre, dédicace…
      STOP_LINE = /\A(table des mati[eè]res|sommaire|table|contents|premier chapitre|chapitre\b.*|chapter\b.*|pr[ée]face|avant-propos)\z/i
      STOP_NUMERAL = /\A([IVX]{1,4}|1)\.?\z/ # « I », « II. » : début du premier chapitre (majuscules seulement)
      # Lignes d'une page de titre qui ne sont jamais le titre.
      NOISE_LINE = Regexp.union(
        /oceanofpdf|www\.|https?:|\.(com|org|fr|net)\b|ebooks?\s+libres|isbn|copyright|©|tous\s+droits/i,
        /\A(les\s+)?[ée]ditions?\b|\Acollection\b|traduit|traduction|illustr|\Ade\z|\Apar\b|\Atome\b/i,
        /\A\(?\d{3,4}\)?\z|\A[-–—\s\d]+\z/
      )
      JUNK_PDF_TITLE = /microsoft|untitled|sans titre|\.(docx?|pdf|odt|indd)\b|\Adocument\d*\z/i

      def self.read(path, filename: nil) = new(path, filename).read

      def initialize(path, filename)
        @path = path.to_s
        @filename = filename.presence || File.basename(@path)
      end

      def read
        reader = PDF::Reader.new(@path)
        info = reader.info || {}
        pages = reader.pages.first(SAMPLE_PAGES).map { |page| safe_text(page) }
        @author = clean(info[:Author]).then { |a| a.present? ? Text.display_name(a) : nil }
        @pdf_titles = pdf_title_variants(clean(info[:Title]))
        @file_titles = filename_variants
        lines = title_page_lines(pages.first(TITLE_PAGES))
        candidates = rank(title_page_candidates(lines))
        Identity.new(title: candidates.first&.fetch("title") || "Roman sans titre", author: @author,
                     pages: reader.page_count, language: Text.language(pages.join("\n")),
                     candidates: candidates, title_page_text: lines.join("\n").truncate(1500))
      rescue PDF::Reader::MalformedPDFError, PDF::Reader::UnsupportedFeatureError, PDF::Reader::EncryptedPDFError
        raise Unreadable, "Ce PDF est illisible ou protégé : impossible de l'analyser."
      end

      private

      def safe_text(page)
        page.text.to_s
      rescue StandardError
        ""
      end

      # Lignes des premières pages, jusqu'à la table des matières ou au premier chapitre.
      def title_page_lines(pages)
        pages.each_with_object([]) do |text, lines|
          text.each_line do |raw|
            line = clean_line(raw)
            return lines if (line.match?(STOP_LINE) || line.match?(STOP_NUMERAL)) && lines.compact_blank.any?
            next if line.length < 2 || line.length > MAX_LINE || !line.match?(/\p{L}{2}/) || line.match?(NOISE_LINE)

            lines << line
          end
          lines << "" # séparation entre deux pages
        end
      end

      # Les PDF « Ebooks libres et gratuits » écrivent ces mots verticalement à gauche de la page de titre :
      # « t        DE L'AUTRE CÔTÉ » -> « DE L'AUTRE CÔTÉ ».
      def clean_line(raw)
        raw.to_s.tr("\t", " ").sub(/\A\s*[\p{L}»«]\s{3,}/, "").squish.sub(/\A[»«]\s*/, "")
      end

      # Une ligne, ou deux à trois lignes consécutives (titre sur plusieurs lignes).
      def title_page_candidates(lines)
        blocks = lines.slice_when { |a, b| a.empty? || b.empty? }.map { |block| block.compact_blank }
        from_page = blocks.flat_map do |block|
          block = block.reject { |line| author_line?(line) }
          (1..3).flat_map { |size| block.each_cons(size).map { |group| group.join(" ") } }
        end
        from_page.map { |t| [t, "pdf_title_page"] } + @pdf_titles.map { |t| [t, "pdf_metadata"] } +
          @file_titles.map { |t| [t, "filename"] }
      end

      def author_line?(line)
        @author.present? && Text.similarity(line, @author) >= 0.6
      end

      # Score : accord avec les autres indices (métadonnées, nom de fichier), page de titre privilégiée.
      def rank(candidates)
        scored = candidates.filter_map do |title, source|
          count = Text.words(title).size
          next if count.zero? || count > 15

          agreement = (2.0 * best_similarity(title, @pdf_titles)) + (1.5 * best_similarity(title, @file_titles))
          bonus = { "pdf_title_page" => 0.6, "pdf_metadata" => 0.3, "filename" => 0.0 }.fetch(source)
          bonus += 0.2 unless title.match?(/\p{Ll}/) # les titres de couverture sont souvent en capitales
          { "title" => Text.display_title(title), "source" => source, "score" => (agreement + bonus).round(3) }
        end
        scored.sort_by { |c| -c["score"] }.uniq { |c| Text.normalize(c["title"]) }.first(MAX_CANDIDATES)
      end

      def best_similarity(title, references)
        references.map { |ref| Text.similarity(title, ref) }.max || 0.0
      end

      # « Bilbo le Hobbit - Illustré par l'Auteur » -> ["Bilbo le Hobbit - Illustré par l'Auteur", "Bilbo le Hobbit"]
      def pdf_title_variants(title)
        return [] if title.blank? || title.match?(JUNK_PDF_TITLE)

        [title, title.split(/\s+[-–—:]\s+|\s*\(/).first].compact_blank.uniq
      end

      # « _OceanofPDF.com_Le_Proscrit_French_Edition_-_Dumas_Alexandre.pdf » -> ["Le Proscrit", …]
      def filename_variants
        base = File.basename(@filename.to_s, ".*")
        base = base.gsub(/oceanofpdf\.com|french[\s_]+edition|\(\d+\)/i, " ").tr("_", " ").squish
        parts = base.split(/\s+-\s+/)
        parts += parts.flat_map { |part| part.split(/(?<=\p{L})-(?=\p{Lu})/) } # « Bilbo_le_Hobbit-JRR_Tolkien »
        ([base] + parts).map(&:squish).select { |part| Text.words(part).size >= 2 || parts.size == 1 }
                        .reject { |part| author_line?(part) }.uniq
      end

      # Les métadonnées PDF peuvent être en UTF-16 (avec BOM) ou contenir des octets invalides.
      def clean(value)
        text = value.to_s.b
        text = text.byteslice(2..).force_encoding("UTF-16BE").encode("UTF-8") if text.start_with?("\xFE\xFF".b)
        text.force_encoding("UTF-8").scrub("").squish.truncate(200)
      rescue EncodingError
        ""
      end
    end
  end
end
