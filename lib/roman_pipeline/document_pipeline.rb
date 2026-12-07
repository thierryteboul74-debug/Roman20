require "digest"
unless defined?(Rails)
  require_relative "pdf_extractor"
  require_relative "text_cleaner"
  require_relative "structure_audit"
  require_relative "pdf_outline"
  require_relative "structure_parser"
  require_relative "chunker"
end

module RomanPipeline
  class DocumentPipeline
    RAW_PAGE_SEPARATOR = "\n\f\n"
    ASSEMBLY_VERSION = "canonical-page-assembly/1"
    CLEANING_VERSION = "#{TextCleaner::VERSION}/#{ASSEMBLY_VERSION}"
    SEGMENTATION_VERSION = "#{StructureParser::VERSION}/#{Chunker::VERSION}"

    def self.build(pdf_path)
      raw_pages = PdfExtractor.extract(pdf_path)
      cleaned_pages = TextCleaner.clean_pages(raw_pages)
      expected_pages = (1..raw_pages.length).to_a
      unless raw_pages.map { |page| page[:page] } == expected_pages &&
          cleaned_pages.map { |page| page[:page] } == expected_pages
        raise "L'extraction et le nettoyage doivent conserver toutes les pages dans l'ordre"
      end

      raw_text, raw_ranges = assemble_pages(raw_pages) { |_previous, _current| RAW_PAGE_SEPARATOR }
      cleaned_text, cleaned_ranges = assemble_cleaned_pages(cleaned_pages)
      raw_ranges_by_page = raw_ranges.to_h { |range| [range[:page], range] }
      cleaned_ranges_by_page = cleaned_ranges.to_h { |range| [range[:page], range] }

      pages = raw_pages.zip(cleaned_pages).map do |raw_page, cleaned_page|
        raw_range = raw_ranges_by_page.fetch(raw_page[:page])
        cleaned_range = cleaned_ranges_by_page.fetch(raw_page[:page])
        {
          page: raw_page[:page],
          raw_text: raw_page[:text],
          cleaned_text: cleaned_page[:text],
          raw_start_offset: raw_range[:start_offset],
          raw_end_offset: raw_range[:end_offset],
          raw_separator_after: raw_range[:separator_after],
          raw_separator_start_offset: raw_range[:separator_start_offset],
          raw_separator_end_offset: raw_range[:separator_end_offset],
          cleaned_start_offset: cleaned_range[:start_offset],
          cleaned_end_offset: cleaned_range[:end_offset],
          cleaned_start_char: cleaned_range[:start_char],
          cleaned_end_char: cleaned_range[:end_char],
          separator_after: cleaned_range[:separator_after],
          separator_start_offset: cleaned_range[:separator_start_offset],
          separator_end_offset: cleaned_range[:separator_end_offset],
          paragraph_start: cleaned_page[:paragraph_start]
        }
      end

      document = {
        original_pdf_path: File.expand_path(pdf_path),
        source_filename: File.basename(pdf_path),
        pdf_sha256: Digest::SHA256.file(pdf_path).hexdigest,
        extraction_version: PdfExtractor::VERSION,
        cleaning_version: CLEANING_VERSION,
        segmentation_version: SEGMENTATION_VERSION,
        raw_text: raw_text,
        cleaned_text: cleaned_text,
        pages: pages
      }
      # Signets du PDF et heuristiques sur le texte : le meilleur découpage est retenu (StructureParser.segment).
      segmentation = StructureParser.segment(cleaned_text, pages, outline: PdfOutline.read(pdf_path))
      document[:sections] = segmentation[:sections]
      document[:structure_source] = segmentation[:source]
      document
    end

    def self.assemble_pages(pages)
      page_numbers = pages.map { |page| page.fetch(:page) }
      unless page_numbers.all? { |page_number| page_number.is_a?(Integer) && page_number.positive? } &&
          page_numbers.each_cons(2).all? { |previous, current| previous < current }
        raise ArgumentError, "Les pages doivent être numérotées en ordre strictement croissant"
      end

      text = +""
      ranges = pages.each_with_index.map do |page, index|
        page_text = page.fetch(:text)
        unless page_text.is_a?(String) && page_text.encoding == Encoding::UTF_8 && page_text.valid_encoding?
          raise EncodingError, "Le texte de page doit être un UTF-8 valide"
        end

        start_offset = text.bytesize
        start_char = text.length
        text << page_text
        end_offset = text.bytesize
        end_char = text.length
        separator = index < pages.length - 1 ? yield(page, pages[index + 1]) : ""
        separator_start_offset = text.bytesize
        text << separator

        {
          page: page[:page],
          start_offset: start_offset,
          end_offset: end_offset,
          start_char: start_char,
          end_char: end_char,
          separator_after: separator,
          separator_start_offset: separator_start_offset,
          separator_end_offset: text.bytesize
        }
      end

      [text, ranges]
    end

    def self.assemble_cleaned_pages(pages)
      previous_nonempty = pages.first unless pages.first&.dig(:text).to_s.empty?
      assemble_pages(pages) do |_previous_page, current_page|
        current_text = current_page[:text].to_s
        if current_text.empty?
          ""
        elsif previous_nonempty
          separator = cleaned_page_separator(
            previous_nonempty[:text].to_s,
            current_text,
            current_page[:paragraph_start]
          )
          previous_nonempty = current_page
          separator
        else
          previous_nonempty = current_page
          ""
        end
      end
    end

    def self.cleaned_page_separator(previous_text, current_text, paragraph_start)
      if paragraph_start
        existing_newlines = previous_text[/\n*\z/].to_s.length + current_text[/\A\n*/].to_s.length
        return "\n" * [2 - existing_newlines, 0].max
      end

      return "" if previous_text.match?(/\s\z/) || current_text.match?(/\A\s/)

      " "
    end
  end
end
