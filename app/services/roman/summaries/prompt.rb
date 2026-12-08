# Prompts et schémas JSON des résumés (summary-v2, summary-macro-v2). Toute modification change prompt_sha256 :
# de nouveaux résumés sont alors produits (les anciens restent, insertion seule, et restent servis tant que la
# nouvelle série n'est pas complète : Roman::Rag::Retriever.served_prompt_sha).
#
# v2 (déc. 2026, audit du Narrative Backbone) : règles de FIDÉLITÉ ajoutées après deux erreurs relevées sur le
# roman pilote. Ch. X : « Fix décide de suivre Fogg dans le train » alors que Fix renonce à monter (intention prise
# pour un acte). Ch. XIII : le sauvetage d'Aouda attribué à un « rajah qui se redresse » alors que le texte révèle
# que c'est Passepartout, substitué au mort (apparence prise pour la réalité).
module Roman
  module Summaries
    module Prompt
      module_function

      # Règles communes aux résumés rédigés à partir du TEXTE (chapitre, épisode).
      FIDELITY_RULES = <<~TEXT.freeze
        Fidélité au texte (règles prioritaires) :
        - Un événement est une action ACCOMPLIE. Une intention, un projet, une hésitation ou un geste interrompu
          (« il allait… quand », « il voulut… », « il songea à… ») n'est pas un événement accompli : si le personnage
          renonce, l'événement est sa renonciation.
        - Attribue chaque action à celui qui l'accomplit RÉELLEMENT. Quand le texte révèle plus loin qui a agi
          (déguisement, substitution, quiproquo, révélation), retiens ce que le texte révèle, pas l'apparence.
        - "summary" et "events" racontent la même chose : aucune contradiction entre eux.
      TEXT

      CHAPTER_SYSTEM = <<~TEXT.freeze
        Tu résumes UN chapitre d'un roman en français, pour un assistant de lecture qui devra répondre à des
        questions précises (qui, quoi, où, quand, comment, pourquoi) et à des questions sur l'ensemble du récit.
        Règles :
        - "summary" : 150 à 250 mots, au présent, dans l'ordre exact du chapitre. Garde les faits décisifs :
          causes et conséquences, décisions, montants, dates et heures, noms de lieux, de navires et de trains.
        - "events" : 3 à 10 événements dans l'ordre, chacun avec le lieu où il se DÉROULE réellement
          (pas un lieu seulement évoqué), les personnages impliqués et le moyen de transport s'il y en a un.
        - "places_in_order" : lieux où l'action se déroule, dans l'ordre (pas les lieux seulement cités).
        - "transports" : moyens de transport effectivement utilisés, dans l'ordre (ex. « train Bombay → Kholby »).
        - "time_markers" : repères de temps explicites (date, jour, heure, retard ou avance sur le programme).
        - "characters" : personnages présents. Utilise leur nom le plus complet.
        N'invente rien : uniquement ce que dit le texte. Liste vide si une rubrique ne s'applique pas.
        #{FIDELITY_RULES}
      TEXT

      BOOK_SYSTEM = <<~TEXT.freeze
        À partir des résumés de TOUS les chapitres d'un roman, dans l'ordre, rédige une synthèse fiable pour un
        assistant de lecture. Règles :
        - "synopsis" : 400 à 600 mots, tout le récit dans l'ordre, du début au dénouement.
        - "itinerary" : chaque étape géographique où l'action se déroule, dans l'ordre du récit, avec les numéros
          de chapitres concernés et le moyen de transport pour rejoindre l'étape suivante. Ne confonds pas une
          escale réelle avec un lieu seulement mentionné.
        - "characters" : personnages principaux, leur rôle et leur évolution au fil du récit.
        - "themes" : grands thèmes du roman, formulés en une phrase chacun, appuyés sur le récit.
        - "ending" : le dénouement précis (comment il se produit et ce qu'il révèle).
        N'utilise que les résumés fournis : n'ajoute aucune connaissance extérieure.
      TEXT

      PART_SYSTEM = <<~TEXT.freeze
        À partir des résumés de TOUS les chapitres d'une partie d'un roman, dans l'ordre, rédige un résumé fidèle
        de cette partie pour un assistant de lecture. Règles :
        - "summary" : 200 à 350 mots, au présent, dans l'ordre exact de la partie. Synthétise l'arc narratif,
          les faits décisifs, les lieux parcourus et l'évolution des personnages au cours de cette partie.
        - "events" : 4 à 12 événements majeurs dans l'ordre, chacun avec le lieu où il se DÉROULE réellement,
          les personnages impliqués et le moyen de transport s'il y en a un.
        - "places_in_order", "transports", "time_markers", "characters" : dans l'ordre de la partie.
        N'utilise que les résumés de chapitres fournis : n'ajoute aucune connaissance extérieure. Liste vide si une rubrique ne s'applique pas.
      TEXT

      MACRO_SYSTEM = <<~TEXT.freeze
        Tu résumes UN épisode (quelques pages consécutives) d'un roman en français, pour un assistant de lecture
        qui devra répondre à des questions précises sur cet épisode. Règles :
        - "summary" : 80 à 140 mots, dans l'ordre exact du passage : qui fait quoi, où, comment et pourquoi ;
          garde les détails décisifs (montants, heures, noms de lieux, de navires, de trains, moyens employés).
        - "events" : 2 à 6 événements dans l'ordre, avec le lieu où ils se DÉROULENT, les personnages et le transport.
        - "places_in_order", "transports", "time_markers", "characters" : comme dans le texte, dans l'ordre.
        N'invente rien. Liste vide si une rubrique ne s'applique pas.
        #{FIDELITY_RULES}
      TEXT

      def string_list = { type: "array", items: { type: "string" } }

      def chapter_schema
        {
          type: "object", additionalProperties: false,
          required: %w[summary events places_in_order transports time_markers characters],
          properties: {
            summary: { type: "string" },
            events: { type: "array", items: {
              type: "object", additionalProperties: false, required: %w[description place characters transport],
              properties: { description: { type: "string" }, place: { type: "string" },
                            characters: string_list, transport: { type: "string" } }
            } },
            places_in_order: string_list, transports: string_list, time_markers: string_list, characters: string_list
          }
        }
      end

      def book_schema
        {
          type: "object", additionalProperties: false, required: %w[synopsis itinerary characters themes ending],
          properties: {
            synopsis: { type: "string" },
            itinerary: { type: "array", items: {
              type: "object", additionalProperties: false, required: %w[place chapters transport_to_next],
              properties: { place: { type: "string" }, chapters: { type: "array", items: { type: "integer" } },
                            transport_to_next: { type: "string" } }
            } },
            characters: { type: "array", items: {
              type: "object", additionalProperties: false, required: %w[name role evolution],
              properties: { name: { type: "string" }, role: { type: "string" }, evolution: { type: "string" } }
            } },
            themes: string_list, ending: { type: "string" }
          }
        }
      end

      def chapter_user(chapter, text)
        "Chapitre #{chapter.title} (n° #{chapter.position}).\n\nTexte du chapitre :\n\"\"\"\n#{text}\n\"\"\""
      end

      def book_user(chapter_summaries)
        body = chapter_summaries.map { |s| "### Chapitre #{s.chapter.title} (n° #{s.position})\n#{s.context_text}" }
        "Résumés des chapitres, dans l'ordre du récit :\n\n#{body.join("\n\n")}"
      end

      def part_user(part, child_summaries)
        body = child_summaries.map { |s| "### #{s.chapter.title} (n° #{s.position})\n#{s.context_text}" }
        "Partie : #{part.title} (n° #{part.position}).\n\nRésumés des chapitres qui la composent, dans l'ordre :\n\n#{body.join("\n\n")}"
      end

      def macro_user(chunk)
        "Épisode du chapitre #{chunk.chapter&.title} (pages #{chunk.page_start}-#{chunk.page_end}).\n\n" \
          "Texte :\n\"\"\"\n#{chunk.content}\n\"\"\""
      end

      # Empreinte propre aux résumés macro : les résumés de chapitres déjà produits restent valides.
      def macro_sha256
        settings = RomanAi.config.summarization
        Digest::SHA256.hexdigest([settings.macro_prompt_version, settings.model, MACRO_SYSTEM,
                                  chapter_schema.to_json].join("\u0000"))
      end

      def sha256
        settings = RomanAi.config.summarization
        Digest::SHA256.hexdigest([settings.prompt_version, settings.model, CHAPTER_SYSTEM, BOOK_SYSTEM,
                                  chapter_schema.to_json, book_schema.to_json].join("\u0000"))
      end
    end
  end
end
