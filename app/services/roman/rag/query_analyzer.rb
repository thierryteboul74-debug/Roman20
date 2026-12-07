# Analyse déterministe de la question (reprise de RomanPipeline::QueryProcessor du labo, v2.2) :
# intention, mots-clés (noms propres), requête enrichie selon l'intention et, depuis l'étape 4.5,
# PORTÉE (:local = un épisode ; :global = tout le récit, l'ordre des événements, une évolution).
module Roman
  module Rag
    class QueryAnalyzer
      Analysis = Struct.new(:original, :enriched, :keywords, :intent, :scope, keyword_init: true)

      INTENTS = [
        [/\A(qui est|qui etait|qui était|c'est qui|qui sont|qui dirige)\b/, :identification],
        [/\A(où|ou est|d'où|vers où)\b/, :identification],
        [/\A(pourquoi|pour quelle raison|dans quel but)\b/, :causality],
        [
          /\A(quel est le lien|quelle est la relation|quel rapport|quels sont les rapports|comment .* interagissent|quelle relation|quel rôle)\b/, :relation
        ],
        [
          /\A(quand|à quel âge|combien d'années|quelles sont les grandes étapes|quelle est la succession|quel est l'ordre)\b/, :chronology
        ],
        [
          /\A(comment fonctionne|quelle est la contribution|que prévoit|qu'est-ce que|qu'est ce que|en quoi consiste)\b/, :explanation
        ],
        [/\A(à quoi ressemble|quelle est la situation|quel rôle jouent|comment se présente)\b/, :exploration],
        [/\A(que se passe-t-il|qu'arrive-t-il|après|ensuite)\b/, :chronology]
      ].freeze

      # Questions sur l'ensemble du récit : ordre, étapes, évolution, dénouement.
      GLOBAL = Regexp.union(
        /raconte|résume|dans l'ordre|ordre chronologique|successivement|principales étapes|étapes du voyage/i,
        /au cours du (voyage|roman|récit|livre)|tout au long|tout le (roman|voyage|livre|récit)|au fil du/i,
        /évolu|dénouement|fin du roman|dans ce roman|de \p{Lu}[\p{L}-]+ à \p{Lu}[\p{L}-]+/i
      )
      # Questions d'interprétation : jugement, nuance, distinction fait / interprétation.
      INTERPRETATION = Regexp.union(
        /\A(est-il|est-elle|est-ce que|peut-on|en quoi|le roman nous|faut-il)\b/i,
        /réellement|peut-on considérer|interpréter|suffisamment d'éléments|présenté comme|change-t-il|simplement un/i,
        /\best-(il|elle)\b/i
      )

      # Questions sur l'ŒUVRE elle-même (intention, thèmes, construction, titre…) : une interprétation de tout le
      # livre, qui demande le synopsis et les résumés de chapitres plutôt qu'un passage précis.
      WORK = Regexp.union(
        /intention|en écrivant|(avez-vous|as-tu|a-t-il) écrit|écrire (ce|cette|votre|ton|son)|inspir/i,
        /\bth[èe]mes?\b|pourquoi ce titre|(message|morale|portée|construction|structure|style|titre) (du|de ce|de votre|de ton) (livre|roman|récit)/i,
        /\b(ce|votre|ton|son) (livre|roman|récit)\b|\b(cette|votre|ton|son) œuvre\b|sens (du|de ce) (livre|roman|récit)/i
      )

      EXPANSIONS = {
        identification: "biographie identité origine rôle fonction",
        causality: "cause raison motivation origine objectif conséquence",
        relation: "lien relation rencontre alliance conflit interaction",
        chronology: "date année succession chronologie événement",
        explanation: "concept mécanisme fonctionnement définition principe",
        exploration: "contexte description situation environnement",
        interpretation: "caractère sentiments comportement évolution motivation"
      }.freeze

      QUESTION_WORDS = %w[Qui Que Quoi Comment Pourquoi Où Quel Quelle Quels Quelles Quand Combien].freeze

      def self.call(question)
        # Apostrophes typographiques (’, claviers Mac et mobiles) ramenées à ' pour reconnaître « Qu’est-ce que ».
        original = question.to_s.strip.tr("’‘", "''")
        downcased = original.downcase
        intent = INTENTS.find { |pattern, _| downcased.match?(pattern) }&.last || :general
        intent = :interpretation if %i[general explanation identification
                                       causality].include?(intent) && original.match?(INTERPRETATION)
        scope = original.match?(GLOBAL) ? :global : :local
        if original.match?(WORK) && %i[general explanation causality interpretation].include?(intent)
          intent = :interpretation
          scope = :global
        end
        # Noms propres ; élision initiale retirée (« L'Inde » -> « Inde », « Qu'est-ce » écarté).
        keywords = original.scan(/\b[A-ZÀ-ÖØ-Þ][\p{L}\-']+\b/)
                           .map { |w| w.sub(/\A(?:Qu|[LDJMNSTC])'/, "") }
                           .select { |w| w.match?(/\A[A-ZÀ-ÖØ-Þ]/) } - QUESTION_WORDS
        enriched = EXPANSIONS[intent] ? "#{original} #{EXPANSIONS[intent]}" : original
        Analysis.new(original: original, enriched: enriched, keywords: keywords, intent: intent, scope: scope)
      end
    end
  end
end
