require "pdf-reader"

# Roman 2.0 : import d'un roman depuis l'écran « Importer un PDF » (books#new), côté lecteur.
#   - Même PDF (même SHA-256) déjà traité pour n'importe quel livre : rien n'est relancé ni repayé,
#     le livre existant est simplement ajouté à la bibliothèque du lecteur.
#   - Sinon : le livre est créé avec une identité PROVISOIRE (titre et auteur lus dans la page de titre, les
#     métadonnées et le nom du PDF : Roman::Catalog::PdfIdentity), ajouté à la bibliothèque de son importateur,
#     puis deux traitements sont lancés EN PARALLÈLE :
#       Roman::ProcessBookJob : pipeline complet (texte, embeddings, résumés, graphe, activation) ;
#       Roman::EnrichBookJob  : fiche du livre (titre confirmé, auteur, couverture, année) via Open Library.
#     Le livre reste « en cours de traitement » (visible de son seul importateur) jusqu'à ce que les deux
#     soient terminés (Roman::Catalog::BookSheet).
module Roman
  class PdfBookImport
    class InvalidPdf < StandardError; end

    Result = Struct.new(:book, :already_analyzed, keyword_init: true)

    UNKNOWN_AUTHOR = Author::UNKNOWN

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

      book = create_book(read_identity)
      blob = ActiveStorage::Blob.create_and_upload!(io: @file, filename: @file.original_filename,
                                                    content_type: "application/pdf")
      Catalog::PdfCover.attach!(book, @file.tempfile.path) # couverture de repli : le PDF n'est lisible qu'ici
      ProcessBookJob.perform_later(book.id, blob.id, nil, "auto", false)
      EnrichBookJob.perform_later(book.id)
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

    def create_book(identity)
      Book.transaction do
        book = Book.create!(title: identity.title, author: Author.find_or_create_by_full_name!(identity.author),
                            page_number: identity.pages, metadata: initial_metadata(identity))
        add_to_library(book)
        book
      end
    end

    def initial_metadata(identity)
      { "import" => { "state" => "processing", "by_user_id" => @user.id, "enrichment" => "pending",
                      "started_at" => Time.current.iso8601, "source_filename" => @file.original_filename.to_s }
                      .merge(identity.to_metadata),
        "provenance" => { "title" => identity.candidates.first&.fetch("source"),
                          "author" => identity.author.present? ? "pdf_metadata" : nil,
                          "page_number" => "pdf" } }
    end

    def add_to_library(book)
      UsersBook.find_or_create_by!(user: @user, book: book)
    end

    def read_identity
      Catalog::PdfIdentity.read(@file.tempfile.path, filename: @file.original_filename)
    rescue Catalog::PdfIdentity::Unreadable => e
      raise InvalidPdf, e.message
    end
  end
end
