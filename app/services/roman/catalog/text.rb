# Roman 2.0 : outils de texte communs à l'identification d'un livre et à la recherche de sa fiche.
# Comparaisons tolérantes : casse, accents, ponctuation et apostrophes typographiques sont ignorés.
module Roman
  module Catalog
    module Text
      module_function

      STOPWORDS = {
        "fre" => %w[le la les des et une est dans que qui pas pour sur avec il elle ne se du au en un son sa ses],
        "eng" => %w[the and of to was in that it he she his her with for as had not on at but they]
      }.freeze

      # « L’Autre Côté du MIROIR ! » -> "l autre cote du miroir"
      def normalize(text)
        I18n.transliterate(text.to_s.unicode_normalize(:nfkc).tr("’‘`´", "'"), replacement: "")
            .downcase.gsub(/[^a-z0-9]+/, " ").squish
      end

      def words(text) = normalize(text).split

      # Similarité de deux titres (coefficient de Dice sur les mots) : 1.0 = mêmes mots.
      def similarity(left, right)
        a = words(left)
        b = words(right)
        return 0.0 if a.empty? || b.empty?

        common = (a & b).sum { |w| [a.count(w), b.count(w)].min }
        (2.0 * common / (a.size + b.size)).round(3)
      end

      # « LE TOUR DU MONDE EN QUATRE-VINGTS JOURS » -> « Le tour du monde en quatre-vingts jours »
      # Un titre déjà en casse mixte est conservé tel quel.
      def display_title(text)
        title = text.to_s.squish
        return title if title.match?(/\p{Ll}/)

        title.downcase.sub(/\A(\P{L}*)(\p{L})/) { "#{Regexp.last_match(1)}#{Regexp.last_match(2).upcase}" }
      end

      # « Tolkien, J.R.R. » -> « J.R.R. Tolkien » ; « JULES VERNE » -> « Jules Verne »
      def display_name(name)
        text = name.to_s.squish.sub(/,\s*\d{3,4}\s*-\s*(\d{3,4})?\s*\z/, "") # dates des notices : « 1937- »
        text = text.split(/\s*,\s*/, 2).reverse.join(" ") if text.count(",") == 1
        unless text.match?(/\p{Ll}/) # tout en capitales
          text = text.split(/(\s+|-)/).map { |part| part.match?(/\A\p{Lu}{2,}\z/) ? part.capitalize : part }.join
        end
        text.squish
      end

      # « Antoine de Saint-Exupéry » -> ["Antoine de", "Saint-Exupéry"]
      def split_name(name)
        parts = display_name(name).split
        return [nil, nil] if parts.empty?

        [parts[0..-2].join(" ").presence, parts.last]
      end

      # Langue dominante d'un extrait (codes Open Library) : "fre", "eng" ou nil.
      def language(text)
        tokens = words(text).tally
        scores = STOPWORDS.transform_values { |list| list.sum { |w| tokens[w].to_i } }
        best, score = scores.max_by { |_, s| s }
        score >= 5 ? best : nil
      end
    end
  end
end
