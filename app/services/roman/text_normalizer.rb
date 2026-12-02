# Normalisation partagée par le pipeline (alias des entités) et par le chatbot (questions) :
# minuscules, sans accents, ponctuation et apostrophes remplacées par des espaces.
#   Roman::TextNormalizer.normalize("Mr. Fogg, d'Aouda") # => "mr fogg d aouda"
module Roman
  module TextNormalizer
    module_function

    def normalize(text)
      ActiveSupport::Inflector.transliterate(text.to_s.unicode_normalize(:nfkc))
                              .downcase
                              .gsub(/[^a-z0-9]+/, " ")
                              .squish
    end
  end
end
