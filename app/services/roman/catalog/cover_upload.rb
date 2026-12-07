# Roman 2.0 : téléversement manuel de la couverture d'un livre depuis sa fiche.
# Stockée via Active Storage sur le service « covers » (Cloudinary en production/dev si CLOUDINARY_URL est défini,
# disque local en test). L'image est validée sur ses octets réels (JPEG, PNG, GIF, WebP) via ImageInfo.
module Roman
  module Catalog
    class CoverUpload
      class InvalidCover < StandardError; end

      MAX_BYTES = 10.megabytes
      MIN_SIDE = 50
      ALLOWED_FORMATS = %w[jpeg png gif webp].freeze

      def self.call(book:, user:, file:)
        new(book, user, file).call
      end

      def initialize(book, user, file)
        @book = book
        @user = user
        @file = file
      end

      def call
        bytes, info = validate!
        ext = info.format == "jpeg" ? "jpg" : info.format
        content_type = "image/#{info.format}"

        @book.custom_cover.attach(
          io: StringIO.new(bytes),
          filename: "couverture-livre-#{@book.id}.#{ext}",
          content_type: content_type
        )

        url = Rails.application.routes.url_helpers.rails_blob_path(@book.custom_cover.blob, only_path: true)
        cover_meta = {
          "source" => "user",
          "content_type" => content_type,
          "width" => info.width,
          "height" => info.height,
          "bytes" => bytes.bytesize,
          "quality" => PdfCover.quality(info),
          "uploaded_at" => Time.current.iso8601
        }

        Book.transaction do
          @book.lock!
          provenance = @book.metadata.fetch("provenance", {}).merge("image" => "user:#{@user.id}")
          meta = @book.metadata.merge("cover" => cover_meta, "provenance" => provenance)
          @book.update!(image: url, metadata: meta)
        end

        @book.pdf_cover.purge_later if @book.pdf_cover.attached?
        @book
      end

      private

      def validate!
        raise InvalidCover, "Choisis une image (JPEG, PNG, GIF ou WebP)." unless @file.respond_to?(:read)

        bytes = read_bytes
        raise InvalidCover, "Le fichier est vide." if bytes.empty?
        raise InvalidCover, "L'image dépasse la taille maximale autorisée (10 Mo)." if bytes.bytesize > MAX_BYTES

        info = ImageInfo.read(bytes)
        unless info && ALLOWED_FORMATS.include?(info.format)
          raise InvalidCover, "Format d'image non reconnu (formats acceptés : JPEG, PNG, GIF, WebP)."
        end
        if [info.width, info.height].min < MIN_SIDE
          raise InvalidCover, "L'image est trop petite (minimum #{MIN_SIDE} px de côté)."
        end

        [bytes, info]
      end

      def read_bytes
        @file.rewind if @file.respond_to?(:rewind)
        @file.read(MAX_BYTES + 1).to_s.b
      end
    end
  end
end
