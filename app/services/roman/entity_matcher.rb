# Reconnaît une entité du graphe dans un texte (phrase de résumé, description) par son nom et ses alias assez
# distinctifs et fréquents : « la Banque » oui ; « il » ou un bout de phrase pris pour un alias à l'extraction, non.
# Aucun appel IA. Partagé par Roman::EntityPortrait (portrait sans IA) et Roman::Narrative::CharacterContext
# (sources de la fiche personnage).
module Roman
  class EntityMatcher
    MIN_ALIAS = 4        # lettres
    MAX_ALIAS_WORDS = 4  # au-delà : bout de phrase pris pour un alias à l'extraction
    MIN_ALIAS_MENTIONS = 2

    # aliases : [{ alias:, mentions:, ambiguous: }] (forme de GraphExplorer#entity)
    def initialize(name, aliases)
      @name = name
      @aliases = aliases
    end

    def self.for_entity(entity)
      new(entity.name, entity.entity_aliases.map do |a|
        { alias: a.display_alias, mentions: a.mention_count, ambiguous: a.is_ambiguous }
      end)
    end

    # Formes normalisées recherchées, des plus longues aux plus courtes
    def needles
      @needles ||= begin
        aliases = @aliases.select do |a|
          !a[:ambiguous] && a[:mentions].to_i >= MIN_ALIAS_MENTIONS && a[:alias].to_s.split.size <= MAX_ALIAS_WORDS
        end
        aliases = aliases.map { |a| normalize(a[:alias]) }.select { |name| name.length >= MIN_ALIAS }
        ([normalize(@name)] + aliases).compact_blank.uniq.sort_by { |name| -name.length }
      end
    end

    def mentioned_in?(text) = needles.any? { |needle| padded(text).include?(" #{needle} ") }

    # 0 : la phrase commence par l'entité (sujet) ; 1 : elle cite le nom complet ; 2 : un alias ; nil : absente
    def rank(sentence)
      text = padded(sentence)
      found = needles.select { |needle| text.include?(" #{needle} ") }
      return if found.empty?
      return 0 if found.any? { |needle| text.start_with?(" #{needle} ") }

      found.include?(normalize(@name)) ? 1 : 2
    end

    # Le texte, normalisé et encadré d'espaces (recherche de mots entiers)
    def padded(text) = " #{normalize(text)} "

    private

    def normalize(text) = Roman::TextNormalizer.normalize(text)
  end
end
