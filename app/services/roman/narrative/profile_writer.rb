# WI-1a : fiches personnages d'un backbone en construction. Un appel LLM par personnage cité au moins
# `min_mentions` fois (les plus cités d'abord, `max_characters` au plus), à partir de CharacterContext seulement.
#
# Contrôles après génération (aucune confiance aveugle dans le modèle) :
#  - longueur de la fiche ; fiche vide = éléments insuffisants (personnage ignoré) ;
#  - tout nom propre de la fiche doit figurer dans les éléments fournis, ou être celui d'un lieu, d'une organisation
#    ou d'un objet du Knowledge Graph de ce livre (« Terre du Milieu ») : sinon UNE relance avec la liste des noms
#    en cause, puis rejet (le portrait sans IA reste affiché dans l'Explorer). Un personnage absent des éléments
#    reste refusé : c'est là que naîtrait une relation inventée.
# Idempotent : les fiches déjà créées ne sont pas refaites ; après une interruption, les réponses déjà payées sont
# rejouées depuis le cache de la passerelle (coût nul).
module Roman
  module Narrative
    class ProfileWriter
      MIN_LENGTH = 80
      MAX_LENGTH = 700
      # Mot précédé d'un début de phrase ou de citation : sa majuscule ne dit rien (« Impulsif, il… », « « Quelquefois »)
      SENTENCE_START = /(?:\A|[.!?…:;«"“(]\s*)\z/
      # Version du contrôle des noms : elle change le résultat, donc l'empreinte du backbone (Prompt.profile_sha256).
      # names/2 : les noms de lieux, d'organisations et d'objets du graphe du livre sont admis.
      NAME_CHECK_VERSION = "names/2".freeze

      def self.call(backbone, gateway: Roman::Ai::Gateway.new, log: ->(_msg) {})
        new(backbone, gateway, log).call
      end

      # Personnages retenus : [[entity, { mentions:, first:, last: }]], les plus cités d'abord.
      def self.candidates(graph, settings = RomanAi.config.narrative.profiles)
        rows = EntityMention.joins(chunk: :chapter).where(graph_version_id: graph.id)
                            .where(entity_id: graph.entities.where(entity_type: "character").select(:id))
                            .group(:entity_id)
                            .pluck(:entity_id, Arel.sql("COUNT(*)"), Arel.sql("MIN(chapters.position)"),
                                   Arel.sql("MAX(chapters.position)"))
                            .select { |_, count, _, _| count >= settings.min_mentions }
                            .sort_by { |id, count, _, _| [-count, id] }.first(settings.max_characters)
        entities = graph.entities.where(id: rows.map(&:first)).includes(:entity_aliases).index_by(&:id)
        rows.map { |id, count, first, last| [entities.fetch(id), { mentions: count, first: first, last: last }] }
      end

      def initialize(backbone, gateway, log)
        @backbone = backbone
        @graph = backbone.graph_version
        @gateway = gateway
        @log = log
        @settings = RomanAi.config.narrative
        @sha = Prompt.profile_sha256
      end

      # Retourne { created:, total:, skipped:, rejected: } (total : fiches du backbone).
      def call
        done = @backbone.character_profiles.pluck(:entity_id).to_set
        todo = self.class.candidates(@graph, @settings.profiles).reject { |entity, _| done.include?(entity.id) }
        context = CharacterContext.new(@graph, settings: @settings.profiles)
        results = Roman::Parallel.map(todo, concurrency: @settings.concurrency) do |entity, presence|
          write(entity, context.for(entity, presence))
        end
        created = results.select { |r| r[:status] == :created }
        CharacterProfile.transaction { created.each { |r| CharacterProfile.create!(r[:attributes]) } }
        stats = { created: created.size, total: @backbone.character_profiles.count,
                  skipped: results.count { |r| r[:status] == :skipped },
                  rejected: results.count { |r| r[:status] == :rejected } }
        @log.call("Fiches personnages : #{stats[:created]} créées, #{stats[:skipped]} sans matière, " \
                  "#{stats[:rejected]} rejetées (#{stats[:total]} au total)")
        stats
      end

      private

      def write(entity, context)
        return { status: :skipped } unless context

        parsed, call = generate(entity, context.prompt)
        unknown = unknown_names(parsed["summary"], context.prompt)
        attempts = 1
        if unknown.any?
          @log.call("Fiche de #{entity.name} : noms absents des sources (#{unknown.join(', ')}), relance")
          parsed, call = generate(entity, context.prompt + format(Prompt::PROFILE_RETRY, names: unknown.join(", ")))
          unknown = unknown_names(parsed["summary"], context.prompt)
          attempts = 2
        end
        summary = parsed["summary"].to_s.squish
        return { status: :skipped } if summary.empty?
        return rejected(entity, "noms absents des sources : #{unknown.join(', ')}") if unknown.any?
        return rejected(entity, "longueur #{summary.length}") unless summary.length.between?(MIN_LENGTH, MAX_LENGTH)

        used = Array(parsed["used_chapters"]).map(&:to_i) & context.chapters
        { status: :created,
          attributes: { narrative_backbone: @backbone, graph_version: @graph, entity: entity, summary: summary,
                        role_label: parsed["role_label"].to_s.squish.truncate(120).presence,
                        spoiler_chapter: (used.presence || context.chapters).max,
                        sources: context.sources.merge(used_chapters: used, attempts: attempts),
                        model: @settings.model, prompt_sha256: @sha, llm_call: call } }
      end

      def generate(entity, prompt)
        @gateway.complete_json_for_pipeline(
          run: @backbone.pipeline_run, purpose: "character_profile", model: @settings.model,
          system: Prompt::PROFILE_SYSTEM, prompt: prompt, schema: Prompt.profile_schema,
          max_tokens: @settings.profiles.max_output_tokens,
          idempotency_key: "pipeline:character_profile:nb#{@backbone.id}:e#{entity.id}:#{@sha[0, 12]}:#{SecureRandom.hex(4)}"
        )
      end

      def rejected(entity, reason)
        @log.call("Fiche de #{entity.name} rejetée : #{reason}")
        { status: :rejected }
      end

      # Noms propres de la fiche absents des éléments fournis. Un mot à majuscule hors début de phrase ou de
      # citation est un nom ; il doit figurer (normalisé, mot entier) dans le prompt ou dans un nom du monde du livre.
      def unknown_names(summary, prompt)
        allowed = " #{TextNormalizer.normalize(prompt)} #{world_names} "
        text = summary.to_s
        names = []
        text.scan(/\p{Lu}\p{L}+/) do |word|
          before = text[0...Regexp.last_match.begin(0)]
          names << word unless before.match?(SENTENCE_START)
        end
        names.uniq.reject { |word| allowed.include?(" #{TextNormalizer.normalize(word)} ") }
      end

      # Noms (et alias) des lieux, organisations et objets du graphe : le cadre du récit, établi par le corpus.
      def world_names
        @world_names ||= begin
          world = @graph.entities.where.not(entity_type: "character")
          names = world.pluck(:name) + EntityAlias.where(entity_id: world.select(:id)).pluck(:display_alias)
          names.compact.map { |name| TextNormalizer.normalize(name) }.uniq.join(" ")
        end
      end
    end
  end
end
