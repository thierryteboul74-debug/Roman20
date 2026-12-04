require "pdf-reader"
require "zlib"

# Roman 2.0 : couverture de repli tirée du PDF lui-même, quand Open Library n'en fournit pas de valable
# (aucune édition illustrée, ou source injoignable).
#   - À l'import (Roman::PdfBookImport), la plus grande illustration de la PREMIÈRE page est extraite et
#     attachée au livre (book.pdf_cover). Le PDF n'est disponible qu'à ce moment-là : le pipeline le supprime ensuite.
#   - À l'enrichissement (Roman::Catalog::Enricher), elle devient la couverture si aucune autre n'a été retenue.
# Seules les images réellement intégrées à la page sont lues (pas de rendu de la page : aucun outil externe).
# Formats repris tels quels : JPEG (DCTDecode) ; images compressées FlateDecode en RGB ou niveaux de gris,
# réencodées en PNG. Une image trop petite (logo, vignette) ou en bandeau est écartée : pas de couverture plutôt
# qu'une mauvaise.
module Roman
  module Catalog
    module PdfCover
      SOURCE = "pdf".freeze
      PAGE = 1
      PROVENANCE = "#{SOURCE}:page#{PAGE}".freeze # provenance de book.image quand elle vient du PDF
      MIN_SIDE = 300            # px : en dessous, c'est une vignette ou un logo
      RATIO = (0.4..2.5)        # largeur / hauteur : écarte les bandeaux et filets
      GOOD_SIZE = OpenLibrary::GOOD_SIZE

      Image = Struct.new(:bytes, :content_type, :format, :width, :height, keyword_init: true)

      module_function

      # Plus grande illustration acceptable de la première page, ou nil.
      def extract(pdf_path)
        page = PDF::Reader.new(pdf_path).page(PAGE)
        images = page.xobjects.values.select { |x| x.respond_to?(:hash) && x.hash[:Subtype] == :Image }
        images.filter_map { |stream| decode(stream) }
              .select { |img| acceptable?(img) }
              .max_by { |img| img.width * img.height }
      rescue StandardError => e # PDF illisible ou image exotique : pas de couverture de repli, l'import continue
        Rails.logger.info("[Roman::Catalog] Couverture du PDF ignorée : #{e.class} : #{e.message}")
        nil
      end

      # Attache l'illustration de la page 1 au livre (candidate, pas encore affichée).
      def attach!(book, pdf_path)
        image = extract(pdf_path)
        return unless image

        book.pdf_cover.attach(io: StringIO.new(image.bytes), filename: "couverture-pdf.#{image.format == 'jpeg' ? 'jpg' : 'png'}",
                              content_type: image.content_type)
        image
      end

      # Couverture de repli prête à enregistrer dans la fiche (même forme que celle d'Open Library), ou nil.
      def fallback_for(book)
        return unless book.pdf_cover.attached?

        blob = book.pdf_cover.blob
        info = ImageInfo.read(blob.download)
        return unless info

        { "source" => SOURCE, "page" => PAGE,
          "url" => Rails.application.routes.url_helpers.rails_blob_path(blob, only_path: true),
          "content_type" => blob.content_type, "width" => info.width, "height" => info.height,
          "bytes" => blob.byte_size, "quality" => quality(info), "checked_at" => Time.current.iso8601 }
      end

      # La couverture affichée est-elle déjà celle du PDF ?
      def current?(book) = book.metadata.dig("provenance", "image") == PROVENANCE

      def acceptable?(img)
        [img.width, img.height].min >= MIN_SIDE && RATIO.cover?(img.width.to_f / img.height)
      end

      def quality(info)
        info.width >= GOOD_SIZE[0] && info.height >= GOOD_SIZE[1] ? "bonne" : "moyenne"
      end

      def decode(stream)
        filters = Array(stream.hash[:Filter])
        components = components(stream)
        return unless components

        if filters == [:DCTDecode]
          jpeg(stream.data)
        elsif filters == [:FlateDecode] && stream.hash[:BitsPerComponent] == 8
          png(stream.unfiltered_data, stream.hash[:Width].to_i, stream.hash[:Height].to_i, components)
        end
      end

      # 3 (RGB) ou 1 (gris) composantes ; CMYK, palettes et autres espaces sont écartés.
      def components(stream)
        space = stream.hash[:ColorSpace]
        space = space.first if space.is_a?(Array) && space.size == 1 # [:DeviceRGB]
        case space
        when :DeviceRGB, :CalRGB then 3
        when :DeviceGray, :CalGray then 1
        when Array
          n = space[1].respond_to?(:hash) && space.first == :ICCBased ? space[1].hash[:N] : nil
          n if [1, 3].include?(n)
        end
      end

      def jpeg(bytes)
        info = ImageInfo.read(bytes)
        return unless info&.format == "jpeg"

        Image.new(bytes: bytes.b, content_type: "image/jpeg", format: "jpeg", width: info.width, height: info.height)
      end

      # Pixels bruts (8 bits par composante) -> PNG minimal : chaque ligne précédée du filtre 0 (aucun).
      def png(pixels, width, height, components)
        row = width * components
        return unless width.positive? && height.positive? && pixels.bytesize >= row * height

        raw = (0...height).map { |y| "\x00".b + pixels.byteslice(y * row, row) }.join
        header = [width, height, 8, components == 3 ? 2 : 0, 0, 0, 0].pack("NNCCCCC")
        bytes = "\x89PNG\r\n\x1A\n".b + chunk("IHDR", header) + chunk("IDAT", Zlib::Deflate.deflate(raw)) + chunk("IEND", "")
        Image.new(bytes: bytes, content_type: "image/png", format: "png", width: width, height: height)
      end

      def chunk(type, data)
        [data.bytesize].pack("N") + type.b + data.b + [Zlib.crc32(type + data)].pack("N")
      end
    end
  end
end
