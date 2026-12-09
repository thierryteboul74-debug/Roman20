# Roman 2.0, What If : conséquences d'une divergence, AVANT toute narration (CLAUDE.md § 4.6).
# Un seul appel IA (≈ 0,002 $) : à partir de l'événement choisi (description, citations du texte) et des événements
# majeurs qui le suivent dans l'arc, le modèle dit ce que la divergence change, l'effet sur chaque événement suivant
# (conservé, modifié, supprimé, incertain), puis propose 3 hypothèses de branche.
# Première version : sans graphe causal, les effets sont une INTERPRÉTATION du modèle, présentée comme telle.
# Le résultat est enregistré dans la conversation alternative (chats.setup["what_if"]["analysis"]) : pas de table.
module Roman
  module WhatIf
    class Consequences
      EFFECTS = %w[kept modified removed uncertain].freeze
      PLAUSIBILITY = %w[haute moyenne faible].freeze
      MAX_FOLLOWING = 24
      SUMMARY_CHAPTERS = 8

      SYSTEM = <<~PROMPT.freeze
        Tu analyses une divergence dans le roman « %{book} » de %{author} pour un module « Et si… ? ».
        Tu raisonnes comme un éditeur rigoureux, pas comme un conteur : aucune narration ici.
        Règles :
        - L'histoire originale, c'est UNIQUEMENT ce qui est donné (événements, citations). N'ajoute aucun fait du roman.
        - Raisonne sur les CONDITIONS de chaque événement suivant : qui doit être où, quand, avec quoi, en sachant quoi.
          Si la divergence supprime une condition, l'événement est « removed » (il ne peut plus avoir lieu) ou
          « modified » (il a lieu autrement, plus tard, ailleurs, avec d'autres personnes).
        - Une succession dans le temps n'est pas une causalité : un événement que la divergence n'atteint pas reste « kept ».
        - Ne supprime pas en bloc : un événement peut rester possible par un autre chemin (alors « modified »).
        - Sois cohérent avec tes propres verdicts : ce qui dépend d'un événement « removed » (une personne qu'il fait
          entrer dans l'histoire, un objet, un lieu, une rencontre) n'a plus lieu non plus, ou se passe autrement
          d'une manière que tu expliques concrètement.
        - Un personnage que le héros rencontre après la divergence n'est pas encore connu de lui.
        - « uncertain » seulement si c'est vraiment indécidable : au plus un tiers des événements.
        - Donne un verdict pour CHAQUE événement suivant fourni, dans l'ordre, avec sa clé exacte (champ key).
        - Chaque explication est une phrase complète et affirmative (sujet, verbe, raison), de 20 mots au plus, qui dit
          ce qui se passe à la place ; pas de « pourrait » en série. En français, sans emoji.
      PROMPT

      SCHEMA = {
        type: "object", additionalProperties: false,
        required: %w[original change consequences hypotheses],
        properties: {
          original: { type: "string", description: "Ce qui se passe dans le roman à ce moment (1 à 2 phrases)" },
          change: { type: "string", description: "Ce que la divergence change, concrètement (1 phrase)" },
          consequences: {
            type: "array",
            items: {
              type: "object", additionalProperties: false, required: %w[key effect explanation],
              properties: { key: { type: "string" }, effect: { type: "string", enum: EFFECTS },
                            explanation: { type: "string", description: "Pourquoi, en une phrase" } }
            }
          },
          hypotheses: {
            type: "array", minItems: 3, maxItems: 3,
            items: {
              type: "object", additionalProperties: false, required: %w[title summary plausibility],
              properties: { title: { type: "string", description: "3 à 8 mots" },
                            summary: { type: "string", description: "La branche en 2 phrases" },
                            plausibility: { type: "string", enum: PLAUSIBILITY } }
            }
          }
        }
      }.freeze

      def self.call(arc:, node:, divergence:, chat:, gateway: Roman::Ai::Gateway.new)
        new(arc, node, divergence, chat, gateway).call
      end

      def initialize(arc, node, divergence, chat, gateway)
        @arc = arc
        @node = node
        @divergence = divergence
        @chat = chat
        @gateway = gateway
      end

      def call
        settings = RomanAi.config.chat
        parsed = @gateway.complete_json_for_conversation(
          chat: @chat, purpose: "chat_answer", model: settings.model, max_tokens: 1800, schema: SCHEMA,
          system: format(SYSTEM, book: @arc.book.title, author: @arc.book.author&.full_name), prompt: prompt
        )
        clean(parsed)
      end

      private

      def following = @arc.after(@node).first(MAX_FOLLOWING)

      # Chapitre de la divergence et suivants, jusqu'au dernier événement évalué (au plus SUMMARY_CHAPTERS).
      def chapter_summaries
        first = @node.chapter.position
        last = [following.last&.chapter&.position || first, first + SUMMARY_CHAPTERS - 1].min
        corpus = @node.event.corpus_version
        Roman::Rag::Retriever.chapter_summaries(corpus).joins(:chapter).where(level: "chapter")
                             .where(chapters: { position: first..last }).order("chapters.position")
                             .map { |summary| "- #{summary.chapter.title} : #{summary.content.squish.truncate(700)}" }
                             .join("\n").presence || "(aucun)"
      end

      def prompt
        quotes = @arc.quotes(@node).map { |q| "« #{q.squish.truncate(400)} »" }.join("\n")
        <<~PROMPT
          Événement choisi (chapitre « #{@node.chapter.title} ») : #{@node.title}
          Ce que dit le registre : #{@node.description}
          #{"Ce que dit le texte :\n#{quotes}" if quotes.present?}

          Ce qui précède : #{@arc.before(@node).map(&:title).join(' ; ').presence || 'début du roman'}

          Résumés des chapitres qui suivent (pour lire les enchaînements et les conditions) :
          #{chapter_summaries}

          Divergence proposée par le lecteur : « #{@divergence} »

          Événements majeurs suivants, dans l'ordre de l'histoire (key | titre | description) :
          #{following.map { |n| "#{n.stable_key} | #{n.title} | #{n.description.squish.truncate(220)}" }.join("\n")}

          Donne l'original, le changement, puis l'effet de la divergence sur CHACUN des #{following.size} événements
          suivants, puis 3 hypothèses de branche différentes (de la plus plausible à la plus audacieuse).
        PROMPT
      end

      # Ne garde que des clés connues et des valeurs attendues : la réponse du modèle n'est jamais affichée telle quelle.
      def clean(parsed)
        keys = following.map(&:stable_key)
        consequences = Array(parsed["consequences"]).select { |c| keys.include?(c["key"]) && EFFECTS.include?(c["effect"]) }
                                                    .uniq { |c| c["key"] }
                                                    .map { |c| c.slice("key", "effect", "explanation") }
        hypotheses = Array(parsed["hypotheses"]).first(3).map do |h|
          h.slice("title", "summary").merge("plausibility" => PLAUSIBILITY.include?(h["plausibility"]) ? h["plausibility"] : "moyenne")
        end
        { "original" => parsed["original"].to_s, "change" => parsed["change"].to_s,
          "consequences" => consequences, "hypotheses" => hypotheses }
      end
    end
  end
end
