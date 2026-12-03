require Rails.root.join("lib/roman_pipeline/document_pipeline").to_s

# Étape 1 du pipeline : PDF -> version de corpus (texte nettoyé, chapitres, chunks macro/méso/micro).
# Réutilise À L'IDENTIQUE le pipeline d'ingestion du laboratoire (lib/roman_pipeline).
# Idempotent : si ce PDF (même SHA-256) a déjà une version non échouée pour ce livre, elle est réutilisée.
# Retraitement (reprocess: true) : la version existante n'est réutilisée que si elle a été produite par
# le pipeline ACTUEL (extraction, nettoyage, découpage) ; sinon une nouvelle version est créée.
# Atomique : tout l'import est dans une transaction (pas de version à moitié découpée).
module Roman
  module Ingestion
    class Importer
      def self.call(book:, pdf_path:, reprocess: false)
        new(book, pdf_path, reprocess).call
      end

      # Versions du pipeline local enregistrées avec chaque corpus.
      def self.pipeline_signature
        { "extractor_version" => RomanPipeline::PdfExtractor::VERSION,
          "chunker_version" => RomanPipeline::DocumentPipeline::SEGMENTATION_VERSION,
          "cleaning_version" => RomanPipeline::DocumentPipeline::CLEANING_VERSION }
      end

      def initialize(book, pdf_path, reprocess = false)
        @book = book
        @pdf_path = pdf_path.to_s
        @reprocess = reprocess
      end

      def call
        sha = Digest::SHA256.file(@pdf_path).hexdigest
        existing = @book.corpus_versions.where(source_sha256: sha).where.not(status: "failed").order(:version).last
        return existing if existing && !(@reprocess && existing.outdated_pipeline?)

        document = RomanPipeline::DocumentPipeline.build(@pdf_path)
        chunks = RomanPipeline::Chunker.new.build_document(document[:cleaned_text], pages: document[:pages],
                                                                                    sections: document[:sections])
        CorpusVersion.transaction do
          corpus = CorpusVersion.start_ingestion!(book: @book, source_filename: File.basename(@pdf_path),
                                                  source_sha256: sha)
          corpus.pdf.attach(io: File.open(@pdf_path), filename: File.basename(@pdf_path),
                            content_type: "application/pdf")
          corpus.update!(status: "chunking", content: document[:cleaned_text],
                         extractor_version: document[:extraction_version],
                         chunker_version: document[:segmentation_version],
                         cleaning_version: document[:cleaning_version])
          chapters = create_chapters(corpus, document[:sections])
          create_chunks(corpus, chunks, chapters)
          corpus.update!(status: "embedding")
          corpus
        end
      end

      private

      def create_chapters(corpus, sections)
        sections.each_with_index.filter_map do |section, position|
          next if section[:canonical_end_char] <= section[:canonical_start_char]

          corpus.chapters.create!(position: position, title: section[:title].to_s.truncate(250),
                                  start_char: section[:canonical_start_char], end_char: section[:canonical_end_char])
        end
      end

      # Les ids du labo (UUID) sont traduits en ids PostgreSQL ; les parents sont créés avant les enfants.
      def create_chunks(corpus, chunks, chapters)
        ids = {}
        %w[macro meso micro].each do |level|
          chunks.select { |c| c[:level] == level }.sort_by { |c| c[:char_start] }.each_with_index do |c, position|
            record = Chunk.create!(
              corpus_version: corpus, level: level, position: position, content: c[:text],
              parent_id: c[:parent_id] && ids.fetch(c[:parent_id]),
              chapter: chapters.find { |ch| c[:char_start] >= ch.start_char && c[:char_start] < ch.end_char },
              start_char: c[:char_start], end_char: c[:char_end], token_count: c[:token_count],
              page_start: c[:start_page], page_end: c[:end_page]
            )
            ids[c[:id]] = record.id
          end
        end
      end
    end
  end
end
