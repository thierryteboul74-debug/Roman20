# Couche « branches » du Narrative Backbone : les embranchements que le What If propose au lecteur, en mots simples
# (décision d'équipe du 2026-12-09 : l'arc n'est jamais montré, il sert à proposer ces questions).
# UN appel IA par backbone (≈ 0,001 $) : parmi les grands moments du registre (MajorEvents), le modèle choisit ceux
# où l'histoire aurait pu bifurquer et formule pour chacun une question « Et si … ? ».
# Garde-fous (Ruby) : clés du registre seulement, une question par moment, forme « Et si … ? » imposée, rangs dans
# l'ordre de l'histoire. Le modèle ne reçoit que le registre (titres, descriptions confirmés par le texte).
# Idempotent : des embranchements déjà écrits ne sont pas refaits ; rejoué depuis le cache de la passerelle.
module Roman
  module Narrative
    class BranchPass
      SYSTEM = <<~PROMPT.freeze
        Tu prépares le module « Et si… ? » du roman « %{book} » : des lecteurs choisiront un moment de l'histoire et
        imagineront qu'il se passe autrement. Tu reçois les grands moments du roman, dans l'ordre de l'histoire.
        Règles :
        - Choisis de %{min} à %{max} moments de la liste (clé exacte), répartis du début à la fin de l'histoire.
        - Préfère les moments dont le changement bouleverserait vraiment la suite : un choix, une rencontre, un
          obstacle, un affrontement. Évite les moments sans conséquence.
        - Une seule question par épisode : jamais deux moments du même épisode (un même sauvetage, une même
          traversée), même s'ils sont dans deux chapitres voisins.
        - Pour chacun, une question très simple : elle commence par « Et si », finit par « ? », fait 12 mots au plus,
          et ne change qu'une chose, nommée concrètement (un personnage, un objet, un lieu). Forme attendue :
          « Et si le héros avait manqué le bateau ? ». Pas de jargon, pas de subordonnée.
        - La question part d'un fait du moment choisi, tel que la liste le décrit. N'ajoute aucun fait du roman.
        - Nomme les personnages comme dans les titres (forme courte).
        - interest : une phrase de 20 mots au plus, ce que ce changement mettrait en jeu dans la suite.
        - En français, sans emoji.
      PROMPT

      SCHEMA = {
        type: "object", additionalProperties: false, required: %w[branch_points],
        properties: {
          branch_points: {
            type: "array",
            items: {
              type: "object", additionalProperties: false, required: %w[key question interest],
              properties: { key: { type: "string" }, question: { type: "string" }, interest: { type: "string" } }
            }
          }
        }
      }.freeze

      def self.sha256
        settings = RomanAi.config.narrative.branches
        Digest::SHA256.hexdigest([settings.prompt_version, settings.min_points, settings.max_points,
                                  settings.max_output_tokens, SYSTEM, SCHEMA.to_json].join("\u0000"))
      end

      def self.call(backbone, gateway: Roman::Ai::Gateway.new, log: ->(_msg) {})
        new(backbone, gateway, log).call
      end

      def initialize(backbone, gateway, log)
        @backbone = backbone
        @gateway = gateway
        @log = log
        @settings = RomanAi.config.narrative.branches
      end

      # Retourne le nombre d'embranchements du backbone.
      def call
        return @backbone.narrative_branch_points.count if @backbone.narrative_branch_points.exists?

        events = MajorEvents.call(@backbone.narrative_events.canon.story_ordered
                                           .includes(:chapter, narrative_participants: :entity).to_a)
        if events.size < 3
          @log.call("Embranchements : trop peu de grands moments confirmés (#{events.size}), rien à proposer")
          return 0
        end

        parsed, call = generate(events)
        rows = clean(parsed, events)
        now = Time.current
        @backbone.narrative_branch_points.insert_all!(rows.each_with_index.map do |row, index|
          row.merge(rank: index + 1, llm_call_id: call&.id, created_at: now, updated_at: now)
        end) if rows.any?
        @log.call("Embranchements : #{rows.size} proposés parmi #{events.size} grands moments")
        rows.size
      end

      private

      def generate(events)
        book = @backbone.book
        @gateway.complete_json_for_pipeline(
          run: @backbone.pipeline_run, purpose: "narrative_extraction", model: RomanAi.config.narrative.model,
          system: format(SYSTEM, book: book.title, min: @settings.min_points, max: @settings.max_points),
          prompt: prompt(events), schema: SCHEMA, max_tokens: @settings.max_output_tokens,
          idempotency_key: "pipeline:narrative_extraction:nb#{@backbone.id}:branches:#{self.class.sha256[0, 12]}:" \
                           "#{SecureRandom.hex(4)}"
        )
      end

      def prompt(events)
        lines = events.map do |event|
          people = event.narrative_participants.select { |p| %w[agent patient].include?(p.role) }.map { |p| p.entity.name }.uniq
          [event.stable_key, MajorEvents.chapter_label(event.chapter), event.event_type, event.title,
           event.description.squish.truncate(240), people.join(", ")].join(" | ")
        end
        "Grands moments (clé | chapitre | type | titre | description | personnages) :\n#{lines.join("\n")}"
      end

      # Clés du registre seulement, une question par moment, forme imposée ; ordre de l'histoire.
      def clean(parsed, events)
        order = events.each_with_index.to_h { |event, index| [event.stable_key, [index, event.id]] }
        Array(parsed["branch_points"]).filter_map do |item|
          key = item["key"].to_s
          question = item["question"].to_s.squish.sub(/\s*\?*\z/, " ?")
          next unless order.key?(key) && question.match?(/\AEt si .+ \?\z/) && question.length <= 160

          { key: key, question: question, interest: item["interest"].to_s.squish.truncate(500).presence }
        end.uniq { |row| row[:key] }.first(@settings.max_points).sort_by { |row| order[row[:key]].first }.map do |row|
          { narrative_event_id: order[row[:key]].last, question: row[:question], interest: row[:interest] }
        end
      end
    end
  end
end
