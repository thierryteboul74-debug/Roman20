# Roman 2.0, What If dans le chat (Explorer et Chat) : les 3 points de départ « Et si… ? » d'une histoire alternative,
# tirés du Narrative Backbone actif du livre (CLAUDE.md § 4.6, décision du 9 décembre 2026 : l'écran What If est
# masqué, le What If vit dans le chat).
#   - « Un événement »    : 3 embranchements de la couche « branches » (narrative_branch_points), tirés au hasard et
#                           remis dans l'ordre de l'histoire ; aucun appel IA.
#   - « Une personnalité » : 3 personnages du backbone (character_profiles), une question chacun ; UN appel IA court,
#                           qui ne reçoit que les fiches des personnages (aucun fait du roman ajouté).
# L'anti-spoiler de la conversation s'applique : rien au-delà du marque-page. Sans backbone exploitable (livre pas
# encore enrichi), les points de départ restent ceux de QuestionSuggester (comportement antérieur).
# Rangé dans chats.setup : "starters" (les questions affichées) et "starter_branches" (leur ancrage dans le backbone,
# lu par Roman::WhatIf::Brief quand le lecteur en envoie une).
module Roman
  module WhatIf
    class Starters
      COUNT = 3
      CHARACTER_POOL = 8 # les personnages les plus présents (fiches créées dans cet ordre par ProfileWriter)
      MODEL = QuestionSuggester::MODEL
      QUESTION = /\AEt si .+\?\z/

      PERSONALITY_PROMPT = <<~PROMPT
        Tu aides un lecteur à imaginer une version alternative du livre « %{book} » de %{author}.
        Pour CHAQUE ligne ci-dessous, propose une question qui change UN SEUL trait de caractère du personnage,
        établi par sa fiche (par exemple, le rendre contraire), nommé concrètement. Si un personnage revient sur
        plusieurs lignes, change chaque fois un trait différent.
        Règles : la question commence par « Et si », finit par « ? », fait 14 mots au plus et nomme le personnage
        comme dans la liste. N'ajoute aucun fait absent des fiches. Pas de subordonnée, pas d'emoji.
        Forme attendue : « Et si la Reine de cœur était douce et patiente ? »
        Réponds uniquement par un objet JSON : {"questions": [{"id": 1, "question": "Et si … ?"}]}

        Personnages (numéro | nom | fiche) :
        %{characters}
      PROMPT

      # Range les points de départ dans la conversation (sans l'enregistrer).
      def self.assign(chat)
        branches = new(chat).call
        questions = branches.size >= COUNT ? branches.map { |b| b["question"] } : QuestionSuggester.new(chat).alternative_starters
        branches = [] if branches.size < COUNT
        chat.setup = chat.setup.merge("starters" => questions, "starter_branches" => branches)
      rescue StandardError => e
        Rails.logger.error("[WhatIf::Starters] Points de départ indisponibles : #{e.message}")
        chat.setup = chat.setup.merge("starters" => [], "starter_branches" => [])
      end

      # Points de départ à (re)faire : jamais tirés du backbone (histoire vide créée avant lui, ou nouvelle).
      def self.needed?(chat) = chat.alternative? && !chat.setup.key?("starter_branches") && !chat.messages.exists?

      # Marque-page ou anti-spoiler changé avant le premier message : de nouveaux points de départ, à la bonne limite.
      # Retourne true si la conversation a changé.
      def self.refresh!(chat)
        return false unless chat.alternative? && !chat.messages.exists?

        assign(chat)
        chat.save!
      end

      def initialize(chat)
        @chat = chat
        @book = chat.book
        @backbone = @book.active_narrative_backbone
      end

      # [{ "question", "event_key" }] ou [{ "question", "entity_id" }] ; [] si le backbone ne suffit pas.
      def call
        return [] unless @backbone

        case @chat.alteration_type
        when "evenement" then events
        when "personnalite" then personalities
        else []
        end
      end

      private

      def reading_limit
        return @reading_limit if defined?(@reading_limit)

        @reading_limit = Roman::Rag::Perspective.guard_active?(@chat) ? Roman::Rag::Perspective.reading_limit_for(@chat.user, @book) : nil
      end

      def events
        arc = Arc.new(@book, user: (@chat.user if reading_limit))
        stored = arc.stored_suggestions
        stored.sample(COUNT).sort_by { |s| arc.nodes.index(s.node) }
              .map { |s| { "question" => s.question, "event_key" => s.stable_key } }
      end

      def personalities
        pool = @backbone.character_profiles.includes(:entity).order(:id).to_a
                        .select { |profile| profile.readable_until?(reading_limit) }.first(CHARACTER_POOL)
        return [] if pool.empty?

        # Moins de trois personnages (petit livre) : l'un d'eux revient, avec un autre trait
        profiles = pool.sample(COUNT)
        profiles = profiles.cycle.first(COUNT) if profiles.size < COUNT

        lines = profiles.each_with_index.map do |profile, index|
          "#{index + 1} | #{profile.entity.name} | #{profile.summary.squish.truncate(600)}"
        end
        parsed = ask(format(PERSONALITY_PROMPT, book: @book.title, author: @book.author&.full_name,
                                                characters: lines.join("\n")))
        Array(parsed["questions"]).filter_map do |item|
          profile = profiles[item["id"].to_i - 1] if item["id"].to_i.positive?
          question = item["question"].to_s.squish.delete("«»\"").sub(/\s*\?*\z/, " ?")
          next unless profile && question.match?(QUESTION) && question.length <= 160

          { "question" => question, "entity_id" => profile.entity_id }
        end.uniq { |b| b["question"] }.first(COUNT)
      end

      def ask(prompt)
        rule = BookScope.suggestions_rule(book: @book.title, author: @book.author&.full_name)
        content = RubyLLM.chat(model: MODEL).with_temperature(0.7).ask("#{rule}\n#{prompt}").content.to_s
        JSON.parse(content[/\{.*\}/m] || "{}")
      rescue JSON::ParserError
        {}
      end
    end
  end
end
