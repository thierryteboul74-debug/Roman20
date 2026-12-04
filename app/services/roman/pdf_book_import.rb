require "pdf-reader"

# Roman 2.0 : import d'un roman depuis l'écran « Importer un PDF » (books#new), côté lecteur.
#   - Même PDF (même SHA-256) déjà traité pour n'importe quel livre : rien n'est relancé ni repayé,
#     le livre existant est simplement ajouté à la bibliothèque du lecteur.
#   - Sinon : le livre est créé (titre et auteur lus dans les métadonnées du PDF, à défaut le nom
#     du fichier), ajouté à la bibliothèque, et le pipeline COMPLET est lancé en arrière-plan
#     (Roman::ProcessBookJob : texte, embeddings, résumés, graphe, activation).
module Roman
  class PdfBookImport
    class InvalidPdf < StandardError; end

    Result = Struct.new(:book, :already_analyzed, keyword_init: true)

    UNKNOWN_AUTHOR = "Auteur inconnu".freeze

    def self.call(user:, file:) = new(user, file).call

    def initialize(user, file)
      @user = user
      @file = file
    end

    def call
      raise InvalidPdf, "Choisis un fichier PDF." unless pdf_file?

      if (existing = analyzed_corpus)
        add_to_library(existing.book)
        return Result.new(book: existing.book, already_analyzed: true)
      end

      book = create_book(read_metadata)
      blob = ActiveStorage::Blob.create_and_upload!(io: @file, filename: @file.original_filename,
                                                    content_type: "application/pdf")
      ProcessBookJob.perform_later(book.id, blob.id, nil, "auto", false)
      Result.new(book: book, already_analyzed: false)
    end

    private

    def pdf_file?
      @file.respond_to?(:original_filename) && @file.original_filename.to_s.downcase.end_with?(".pdf")
    end

    # Version de corpus non échouée produite à partir de ce même PDF, pour n'importe quel livre.
    def analyzed_corpus
      sha = Digest::SHA256.file(@file.tempfile.path).hexdigest
      CorpusVersion.where(source_sha256: sha).where.not(status: "failed").order(:version).last
    end

    def create_book(meta)
      Book.transaction do
        book = Book.create!(title: meta[:title], author: find_author(meta[:author]), page_number: meta[:pages])
        add_to_library(book)
        book
      end
    end

    def add_to_library(book)
      UsersBook.find_or_create_by!(user: @user, book: book)
    end

    # « Jules Verne » -> prénom « Jules », nom « Verne ».
    def find_author(full_name)
      parts = full_name.to_s.split
      return Author.find_or_create_by!(first_name: nil, last_name: UNKNOWN_AUTHOR) if parts.empty?

      Author.find_or_create_by!(first_name: parts[0..-2].join(" ").presence, last_name: parts.last)
    end

    def read_metadata
      reader = PDF::Reader.new(@file.tempfile.path)
      info = reader.info || {}
      { title: clean(info[:Title]).presence || title_from_filename,
        author: clean(info[:Author]),
        pages: reader.page_count }
    rescue PDF::Reader::MalformedPDFError, PDF::Reader::UnsupportedFeatureError, PDF::Reader::EncryptedPDFError
      raise InvalidPdf, "Ce PDF est illisible ou protégé : impossible de l'analyser."
    end

    # Les métadonnées PDF peuvent être en UTF-16 (avec BOM) ou contenir des octets invalides.
    def clean(value)
      text = value.to_s.b
      text = text.byteslice(2..).force_encoding("UTF-16BE").encode("UTF-8") if text.start_with?("\xFE\xFF".b)
      text.force_encoding("UTF-8").scrub("").squish.truncate(200)
    rescue EncodingError
      ""
    end

    def title_from_filename
      File.basename(@file.original_filename.to_s, ".*").tr("_-", "  ").squish.presence || "Roman sans titre"
    end
  end
end
