# Fiche d'un livre transférée avec son export (Roman::Transfer) : sans elle, la base d'arrivée devrait déjà
# contenir le livre. Titre, auteur, métadonnées, genres et couvertures (fichiers Active Storage inclus en
# base64 : une URL de blob locale n'a pas de sens dans une autre base). Aucun appel réseau, aucun appel IA.
#   Roman::Transfer::BookSheet.dump(book)            # => Hash (clé "book" de l'export)
#   Roman::Transfer::BookSheet.find_or_create!(sheet) # => Book (existant de même titre, sinon créé)
module Roman
  module Transfer
    module BookSheet
      ATTRIBUTES = %w[title awards description publication_year page_number image metadata].freeze
      ATTACHMENTS = %w[custom_cover pdf_cover].freeze

      module_function

      def dump(book)
        attachments = ATTACHMENTS.filter_map do |name|
          attachment = book.public_send(name)
          next unless attachment.attached?

          blob = attachment.blob
          { "name" => name, "filename" => blob.filename.to_s, "content_type" => blob.content_type,
            "data" => Base64.strict_encode64(blob.download), "displayed" => book.image == blob_path(blob) }
        end
        { "attributes" => book.attributes.slice(*ATTRIBUTES),
          "author" => book.author.attributes.slice("first_name", "last_name", "bio"),
          "genres" => book.genres.order(:name).pluck(:name),
          "attachments" => attachments }
      end

      # Livre existant (sa fiche n'est pas modifiée), sinon créé à partir de la fiche. Existant =
      #   1. celui qui a déjà ce PDF (même SHA-256) : l'import le signalera « déjà importé » ;
      #   2. sinon celui de même titre, casse, accents et ponctuation ignorés (« LE PETIT PRINCE »).
      def find_or_create!(sheet, source_sha256: nil)
        attributes = sheet.fetch("attributes")
        with_pdf(source_sha256) || find_by_title(attributes["title"]) || create!(sheet, attributes)
      end

      def with_pdf(sha256)
        return if sha256.blank?

        Book.joins(:corpus_versions).where(corpus_versions: { source_sha256: sha256 })
            .where.not(corpus_versions: { status: "failed" }).order(:id).first
      end

      def find_by_title(title)
        key = Roman::Catalog::Text.normalize(title)
        return if key.blank?

        Book.order(:id).find { |book| Roman::Catalog::Text.normalize(book.title) == key }
      end

      def create!(sheet, attributes)
        Book.transaction do
          book = Book.create!(attributes.except("image").merge("author" => author(sheet.fetch("author"))))
          sheet.fetch("genres", []).each { |name| book.genres << Genre.find_or_create_by!(name: name) }
          displayed = sheet.fetch("attachments", []).filter_map { |file| attach(book, file) }.first
          image = displayed ? blob_path(displayed) : attributes["image"]
          # Une URL de blob d'une autre base ne mène nulle part : pas d'image plutôt qu'une image cassée.
          image = nil if image.to_s.start_with?("/rails/active_storage/") && !displayed
          book.update!(image: image)
          book
        end
      end

      def author(data)
        Author.find_by(first_name: data["first_name"], last_name: data["last_name"]) ||
          Author.create!(data.slice("first_name", "last_name", "bio"))
      end

      # Attache le fichier ; renvoie son blob s'il était la couverture affichée.
      def attach(book, file)
        name = file.fetch("name")
        raise Error, "pièce jointe inconnue : #{name}" unless ATTACHMENTS.include?(name)

        attachment = book.public_send(name)
        attachment.attach(io: StringIO.new(Base64.strict_decode64(file.fetch("data"))),
                          filename: file["filename"], content_type: file["content_type"])
        attachment.blob if file["displayed"]
      end

      def blob_path(blob) = Rails.application.routes.url_helpers.rails_blob_path(blob, only_path: true)
    end
  end
end
