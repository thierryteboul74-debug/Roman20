# Reconnaît les entités d'un graphe citées dans une question (F6) : correspondance EXACTE sur les
# alias normalisés, plus longue correspondance d'abord, sans chevauchement. Si un alias désigne
# plusieurs entités, on retient la plus mentionnée (puis celle déjà citée dans la conversation)
# et on garde les autres candidates pour la traçabilité.
module Roman
  class AliasResolver
    Match = Struct.new(:entity_id, :normalized_alias, :candidate_entity_ids, :ambiguous, keyword_init: true)

    MAX_WORDS = 4
    STOPWORDS = %w[les des une est que qui quoi dans pour avec sur par pas plus son ses sont aux ont the].freeze

    def initialize(graph_version, preferred_entity_ids: [])
      @graph_version = graph_version
      @preferred = preferred_entity_ids
    end

    def resolve(text)
      tokens = TextNormalizer.normalize(text).split
      aliases = candidate_aliases(tokens)
      consumed = Array.new(tokens.size, false)
      matches = []

      MAX_WORDS.downto(1) do |size|
        tokens.each_cons(size).with_index do |words, start|
          span = (start...(start + size))
          next if span.any? { |i| consumed[i] }

          rows = aliases[words.join(" ")]
          next if rows.blank?

          span.each { |i| consumed[i] = true }
          matches << build_match(words.join(" "), rows)
        end
      end
      matches
    end

    private

    def candidate_aliases(tokens)
      ngrams = (1..MAX_WORDS).flat_map { |n| tokens.each_cons(n).map { |words| words.join(" ") } }
      ngrams.reject! { |g| !g.include?(" ") && (g.length < 3 || STOPWORDS.include?(g)) }
      EntityAlias.where(graph_version: @graph_version, normalized_alias: ngrams.uniq).group_by(&:normalized_alias)
    end

    def build_match(alias_text, rows)
      by_entity = rows.group_by(&:entity_id).transform_values { |list| list.sum(&:mention_count) }
      chosen = by_entity.max_by do |entity_id, mentions|
        [mentions, @preferred.include?(entity_id) ? 1 : 0, -entity_id]
      end.first
      Match.new(entity_id: chosen, normalized_alias: alias_text,
                candidate_entity_ids: by_entity.keys.sort, ambiguous: by_entity.size > 1)
    end
  end
end
