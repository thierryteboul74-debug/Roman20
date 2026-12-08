# Portrait d'une entité SANS IA, tiré des résumés du livre (la fiche de l'Explorer affiche, elle, la fiche
# personnage du Narrative Backbone : CharacterProfile). EntityPortrait.sentences sert aussi à CharacterContext.
#   1. personnage du synopsis : son rôle (« Protagoniste ») et son évolution ;
#   2. sinon, la première phrase d'un résumé de chapitre qui le nomme (de préférence en sujet) ;
#   3. sinon, la description extraite du graphe, si elle parle bien de l'entité.
# Anti-spoiler : avec un marque-page, pas d'évolution (elle raconte la fin) ni de chapitre au-delà du marque-page.
# Retour : { role:, text:, chapter: } (chapter : titre du chapitre résumé, ou nil), ou nil si rien de parlant.
module Roman
  class EntityPortrait
    MIN_SENTENCE = 30
    CHAPTER_OPENING = /\A(?:(?:dans|au cours de|tout au long de) (?:ce|le) chapitre(?: [ivxlcdm]+)?|au chapitre [ivxlcdm]+)\s*,\s*/i

    def initialize(graph, entity, reading_limit: nil)
      @graph = graph
      @entity = entity # fiche de GraphExplorer#entity : name, type, description, aliases
      @reading_limit = reading_limit
      @matcher = EntityMatcher.new(entity[:name], entity[:aliases])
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

    def synopsis_character
      return unless @entity[:type] == "character"

      characters = summaries.book.pick(:structured).to_h["characters"]
      Array(characters).find do |character|
        next unless character.is_a?(Hash) && character["name"].present?

        name = @matcher.padded(character["name"]) # « Inspecteur Fix » pour l'entité « Fix »
        @matcher.needles.any? { |needle| name.include?(" #{needle} ") }
      end
    end

    # Sujet de la phrase > nom complet > alias ; à rang égal, l'ordre du récit
    def chapter_sentence
      best = nil
      chapters = summaries.chapters.joins(:chapter).order("chapters.position")
      chapters = chapters.where(chapters: { position: ..@reading_limit }) if @reading_limit
      chapters.pluck(:content, "chapters.title").each do |content, title|
        self.class.sentences(content).each do |sentence|
          rank = @matcher.rank(sentence)
          best = { rank: rank, text: sentence, chapter: title } if rank && (best.nil? || rank < best[:rank])
          return best if best&.dig(:rank)&.zero?
        end
      end
      best
    end

    # Fin de phrase : ponctuation forte suivie d'un blanc, sauf après une abréviation de civilité (« Mrs. Aouda »).
    SENTENCE_END = /(?<=[.!?…])(?<!\bMr\.)(?<!\bMrs\.)(?<!\bMM\.)(?<!\bM\.)(?<!\bMme\.)(?<!\bMlle\.)(?<!\bDr\.)(?<!\bSt\.)\s+/

    # Phrases d'un résumé, sans l'amorce « Dans ce chapitre, » (partagé avec Roman::Narrative::CharacterContext)
    def self.sentences(content)
      content.to_s.split(SENTENCE_END).map { |s| s.sub(CHAPTER_OPENING, "").squish }
             .map { |s| s[0].to_s.upcase + s[1..].to_s }.select { |s| s.length >= MIN_SENTENCE }
    end

    # Description du graphe : une phrase d'un passage, gardée seulement si elle nomme l'entité
    def described
      description = @entity[:description].to_s.squish
      return if description.length < MIN_SENTENCE || description.match?(/\bpassage\b/i)
      return unless @matcher.mentioned_in?(description)

      { text: description }
    end
  end
end
