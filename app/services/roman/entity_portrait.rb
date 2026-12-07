# Phrase d'ouverture de la fiche d'une entité (Explorer), tirée des résumés du livre : aucun appel IA.
#   1. personnage du synopsis : son rôle (« Protagoniste ») et son évolution ;
#   2. sinon, la première phrase d'un résumé de chapitre qui le nomme (de préférence en sujet) ;
#   3. sinon, la description extraite du graphe, si elle parle bien de l'entité.
# Anti-spoiler : avec un marque-page, pas d'évolution (elle raconte la fin) ni de chapitre au-delà du marque-page.
# Retour : { role:, text:, chapter: } (chapter : titre du chapitre résumé, ou nil), ou nil si rien de parlant.
module Roman
  class EntityPortrait
    MIN_SENTENCE = 30
    MIN_ALIAS = 4        # lettres
    MAX_ALIAS_WORDS = 4  # au-delà : bout de phrase pris pour un alias à l'extraction
    MIN_ALIAS_MENTIONS = 2
    CHAPTER_OPENING = /\A(?:(?:dans|au cours de|tout au long de) (?:ce|le) chapitre(?: [ivxlcdm]+)?|au chapitre [ivxlcdm]+)\s*,\s*/i

    def initialize(graph, entity, reading_limit: nil)
      @graph = graph
      @entity = entity # fiche de GraphExplorer#entity : name, type, description, aliases
      @reading_limit = reading_limit
    end

    def call
      character = synopsis_character
      text = (character && !@reading_limit && character["evolution"].presence) && { text: character["evolution"] }
      text ||= chapter_sentence || described
      role = character && character["role"].presence
      return unless text || role

      { role: role, text: text&.dig(:text), chapter: text&.dig(:chapter) }
    end

    private

    def summaries = Roman::Rag::Retriever.chapter_summaries(@graph.corpus_version)

    def normalize(text) = Roman::TextNormalizer.normalize(text)

    def padded(text) = " #{normalize(text)} "

    # Le nom, et les alias assez distinctifs et fréquents (« la Banque » oui, « il » ou un bout de phrase non)
    def needles
      @needles ||= begin
        aliases = @entity[:aliases].select do |a|
          !a[:ambiguous] && a[:mentions].to_i >= MIN_ALIAS_MENTIONS && a[:alias].split.size <= MAX_ALIAS_WORDS
        end
        aliases = aliases.map { |a| normalize(a[:alias]) }.select { |name| name.length >= MIN_ALIAS }
        ([normalize(@entity[:name])] + aliases).compact_blank.uniq.sort_by { |name| -name.length }
      end
    end

    def synopsis_character
      return unless @entity[:type] == "character"

      characters = summaries.book.pick(:structured).to_h["characters"]
      Array(characters).find do |character|
        next unless character.is_a?(Hash) && character["name"].present?

        name = padded(character["name"]) # « Inspecteur Fix » pour l'entité « Fix »
        needles.any? { |needle| name.include?(" #{needle} ") }
      end
    end

    # Sujet de la phrase > nom complet > alias ; à rang égal, l'ordre du récit
    def chapter_sentence
      best = nil
      chapters = summaries.chapters.joins(:chapter).order("chapters.position")
      chapters = chapters.where(chapters: { position: ..@reading_limit }) if @reading_limit
      chapters.pluck(:content, "chapters.title").each do |content, title|
        sentences(content).each do |sentence|
          rank = rank(sentence)
          best = { rank: rank, text: sentence, chapter: title } if rank && (best.nil? || rank < best[:rank])
          return best if best&.dig(:rank)&.zero?
        end
      end
      best
    end

    def sentences(content)
      content.split(/(?<=[.!?…])\s+/).map { |s| s.sub(CHAPTER_OPENING, "").squish }
             .map { |s| s[0].to_s.upcase + s[1..].to_s }.select { |s| s.length >= MIN_SENTENCE }
    end

    def rank(sentence)
      text = padded(sentence)
      found = needles.select { |needle| text.include?(" #{needle} ") }
      return if found.empty?
      return 0 if found.any? { |needle| text.start_with?(" #{needle} ") }

      found.include?(normalize(@entity[:name])) ? 1 : 2
    end

    # Description du graphe : une phrase d'un passage, gardée seulement si elle nomme l'entité
    def described
      description = @entity[:description].to_s.squish
      return if description.length < MIN_SENTENCE || description.match?(/\bpassage\b/i)
      return unless needles.any? { |needle| padded(description).include?(" #{needle} ") }

      { text: description }
    end
  end
end
