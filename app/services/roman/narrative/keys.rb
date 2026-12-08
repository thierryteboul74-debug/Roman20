# WI-1b : clés lisibles du registre des événements. Une stable_key dit où et quoi
# (« ch12-fogg-decide-sauver-femme ») : chapitre de l'événement et premiers mots porteurs de son titre.
module Roman
  module Narrative
    module Keys
      module_function

      MAX_WORDS = 6
      MAX_LENGTH = 80
      STOPWORDS = %w[
        a au aux avec ce ces dans de des du en et il ils elle elles l la le les leur lui mais ne par pas pour qu que
        qui sa se ses son sur un une y d s n j c m t est sont ont the of and to in an
      ].to_set.freeze

      # Mots porteurs, sans accents, en minuscules et tirets ("" si aucun).
      def slug(text, words: MAX_WORDS)
        tokens = I18n.transliterate(text.to_s).downcase.scan(/[a-z0-9]+/)
        kept = tokens.reject { |word| STOPWORDS.include?(word) }
        (kept.presence || tokens).first(words).join("-")
      end

      # Clé unique dans `taken` (Set, complété) pour un événement du chapitre `chapter` (position).
      def stable_key(chapter, title, taken)
        base = "ch#{chapter}-#{slug(title).presence || 'evenement'}"[0, MAX_LENGTH - 4].delete_suffix("-")
        key = base
        key = "#{base}-#{(2..).find { |n| !taken.include?("#{base}-#{n}") }}" if taken.include?(key)
        taken << key
        key
      end
    end
  end
end
