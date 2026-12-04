# Roman 2.0 : format et dimensions RÉELLES d'une image, lus dans ses octets (JPEG, PNG, GIF, WebP).
# Sans dépendance : seul l'en-tête du fichier est analysé. Retourne nil si l'octet n'est pas une image.
module Roman
  module Catalog
    module ImageInfo
      Info = Struct.new(:format, :width, :height, keyword_init: true)

      module_function

      def read(bytes)
        data = bytes.to_s.b
        if data.start_with?("\xFF\xD8".b) then jpeg(data)
        elsif data.start_with?("\x89PNG\r\n\x1A\n".b) then png(data)
        elsif data.start_with?("GIF8".b) then gif(data)
        elsif data[0, 4] == "RIFF" && data[8, 4] == "WEBP" then webp(data)
        end
      end

      def png(data)
        width, height = data[16, 8].unpack("NN")
        Info.new(format: "png", width: width, height: height)
      end

      def gif(data)
        width, height = data[6, 4].unpack("vv")
        Info.new(format: "gif", width: width, height: height)
      end

      # Marqueurs SOF0..SOF15 (hors DHT, JPG, DAC) : hauteur puis largeur sur 16 bits.
      def jpeg(data)
        offset = 2
        while offset + 9 < data.bytesize
          offset += 1 while data.getbyte(offset) == 0xFF && data.getbyte(offset + 1) == 0xFF
          return nil unless data.getbyte(offset) == 0xFF

          marker = data.getbyte(offset + 1)
          length = data[offset + 2, 2].unpack1("n")
          if (0xC0..0xCF).cover?(marker) && ![0xC4, 0xC8, 0xCC].include?(marker)
            height, width = data[offset + 5, 4].unpack("nn")
            return Info.new(format: "jpeg", width: width, height: height)
          end
          offset += 2 + length
        end
        nil
      end

      def webp(data)
        case data[12, 4]
        when "VP8 " then Info.new(format: "webp", width: data[26, 2].unpack1("v") & 0x3FFF,
                                  height: data[28, 2].unpack1("v") & 0x3FFF)
        when "VP8L"
          bits = data[21, 4].unpack1("V")
          Info.new(format: "webp", width: (bits & 0x3FFF) + 1, height: ((bits >> 14) & 0x3FFF) + 1)
        when "VP8X"
          w = data[24, 3].bytes.each_with_index.sum { |b, i| b << (8 * i) } + 1
          h = data[27, 3].bytes.each_with_index.sum { |b, i| b << (8 * i) } + 1
          Info.new(format: "webp", width: w, height: h)
        end
      end
    end
  end
end
