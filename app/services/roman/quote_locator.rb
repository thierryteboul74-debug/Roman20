# Retrouve une forme ou une citation renvoyée par le LLM dans le TEXTE d'un chunk, et donne sa position : forme
# exacte d'abord ; à défaut, tolérance sur les blancs (retours à la ligne), les apostrophes ’/' puis la casse.
# Le texte enregistré est TOUJOURS celui du chunk, jamais celui du modèle.
# Utilisé par l'extraction du graphe (KnowledgeGraph::ExtractionValidator) et par les preuves du Narrative
# Backbone (Narrative::EvidencePass).
module Roman
  class QuoteLocator
    Match = Struct.new(:text, :start, :end)

    def initialize(text)
      @text = text.to_s
    end

    # Première occurrence de la citation, ou nil (citation trop courte ou introuvable).
    def locate(quote, min_length: 3)
      quote = quote.to_s.strip
      return nil if quote.length < min_length

      matches(quote).first
    end

    # Toutes les occurrences, avec le premier niveau de tolérance qui en trouve.
    def matches(surface)
      [Regexp.new(Regexp.escape(surface)), flexible(surface), flexible(surface, Regexp::IGNORECASE)].each do |pattern|
        found = []
        @text.scan(pattern) do
          match = Regexp.last_match
          found << Match.new(match[0], match.begin(0), match.begin(0) + match[0].length)
        end
        return found if found.any?
      end
      []
    end

    private

    def flexible(surface, options = nil)
      source = surface.split(/\s+/).map { |word| Regexp.escape(word).gsub(/['’]/, "['’]") }.join('\s+')
      Regexp.new(source, options)
    end
  end
end
