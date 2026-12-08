# WI-1b : prompts et schémas JSON du registre des événements (docs/NARRATIVE_BACKBONE_PHASE0.md § 3).
#  - passe macro    : synopsis + résumés de chapitres -> événements STRUCTURANTS (identifier, pas justifier) ;
#  - passe épisodes : un chapitre (résumé + résumés de ses épisodes) -> ses événements, en réutilisant les clés des
#                     événements structurants ;
#  - passe preuves  : texte du chapitre (micro-chunks numérotés) -> verdict et citation EXACTE par événement, avec
#                     correction quand le texte dément le résumé, et retour en arrière quand le texte raconte le fait
#                     après coup (seul le texte, pas un résumé, peut l'attester).
# Toute modification change l'empreinte du backbone (Prompt.backbone_sha256) : un nouveau backbone est construit,
# les réponses identiques déjà payées sont rejouées par le cache de Roman::Ai::Gateway.
module Roman
  module Narrative
    module EventPrompt
      module_function

      TYPES = NarrativeEvent::TYPES
      ROLES = %w[agent patient witness].freeze
      VERDICTS = %w[supported contradicted not_found].freeze

      SOURCE_RULE = <<~TEXT.freeze
        Les résumés fournis sont ta source unique. Tu n'ajoutes AUCUNE connaissance extérieure, même si tu crois
        connaître ce roman : un événement absent des résumés n'existe pas pour toi.
      TEXT

      WRITING_RULES = <<~TEXT.freeze
        Rédaction de chaque événement :
        - Un événement est un fait précis, à un moment précis : pas un thème, pas le résumé d'un chapitre entier.
        - "title" : une phrase courte (12 mots au plus), au présent, qui dit qui fait quoi
          (ex. « Fogg achète un éléphant pour traverser la forêt »).
        - "description" : une ou deux phrases factuelles, au présent, sans interprétation ni jugement.
        - "type" : decision (un personnage choisit, décide, renonce), encounter (rencontre), revelation (un
          personnage apprend ou découvre quelque chose d'important), conflict (affrontement, arrestation, procès,
          dispute), journey (départ, voyage, arrivée), obstacle (ce qui empêche ou retarde), action (acte décisif :
          sauvetage, vol, combat), state (situation qui change : avance, retard, ruine), resolution (dénouement
          d'une intrigue).
        - "characters" : les personnages qui y prennent part, écrits comme dans la liste des personnages quand ils
          y figurent ; "role" : agent (agit, décide), patient (subit, est visé), witness (assiste).
        - "place" : le lieu tel que le nomment les résumés, ou "".
        - "importance" : 5 = pivot de toute l'intrigue ; 4 = tournant d'un personnage ou d'une intrigue
          secondaire ; 3 = étape notable ; 2 ou 1 = détail utile à la suite.
        - "time" : le repère temporel donné par les résumés (date, heure, « le lendemain »), ou "".
        - Aucun lien de cause : c'est un registre, pas une analyse.
      TEXT

      MACRO_SYSTEM = <<~TEXT.freeze
        Tu établis le registre des événements STRUCTURANTS d'un roman : ceux qui font avancer l'histoire et sans
        lesquels la suite ne serait pas la même (décisions, rencontres, révélations, obstacles, conflits,
        tournants, dénouement).
        #{SOURCE_RULE}
        Règles du registre :
        - Retiens le nombre d'événements demandé, dans l'ordre du récit, en couvrant tous les chapitres fournis.
        - "chapter" : le numéro N du chapitre [ch. N] où l'événement est raconté.
        - "key" : identifiant court en minuscules et tirets (ex. "fogg-achete-elephant"), unique dans ta liste
          et différent des clés déjà connues.
        #{WRITING_RULES}
      TEXT

      EPISODE_SYSTEM = <<~TEXT.freeze
        Tu établis le registre des événements d'UN chapitre de roman, épisode par épisode.
        #{SOURCE_RULE}
        Règles du registre :
        - Liste, dans l'ordre du récit, les événements qui font avancer l'histoire : décisions, rencontres,
          révélations, obstacles, conflits, actes décisifs, départs et arrivées. N'en omets aucun : une rencontre,
          une décision ou un obstacle oublié manquera à toute la suite. Pas les descriptions, les digressions ni
          les trajets sans incident. De 2 à 5 événements par épisode.
        - "episode" : le numéro N de l'épisode [épisode N] dont le résumé raconte l'événement.
        - "known_key" : si l'événement est l'un des « événements structurants déjà connus » (même fait, même
          moment), sa clé ; sinon "". Ne réutilise jamais une clé pour un autre fait.
        #{WRITING_RULES}
      TEXT

      EVIDENCE_SYSTEM = <<~TEXT.freeze
        Tu vérifies, sur le TEXTE d'un chapitre de roman, des événements tirés de résumés. Ces résumés peuvent se
        tromper : mauvais personnage, décision inversée ou abandonnée, fait qui n'a pas lieu.
        Source unique : les passages numérotés [P n] fournis. Aucune connaissance extérieure.
        Lis TOUS les passages avant de juger : un personnage peut décider une chose puis y renoncer quelques lignes
        plus loin ; c'est ce qui se passe FINALEMENT qui compte. Exemple : « Il allait monter dans la diligence,
        quand une idée le retint : il resterait. » ne prouve pas « il part en diligence » : c'est "contradicted".
        Pour CHAQUE événement de la liste, renvoie un élément de "checks" avec sa "key" :
        - "verdict" :
          - "supported" : le texte montre cet événement tel qu'il est décrit (mêmes acteurs, même action, même
            issue). Une date ou un détail formulés autrement ne sont pas une contradiction ;
          - "contradicted" : le texte montre que les faits sont autres : autre personnage, décision contraire ou
            abandonnée, événement qui n'a pas lieu ;
          - "not_found" : les passages n'en parlent pas.
        - "passage" : le numéro n du passage [P n] cité ; 0 si "not_found".
        - "quote" : UNE citation continue, copiée caractère pour caractère dans ce seul passage, ponctuation
          comprise : une ou deux phrases entières qui montrent ce qui se passe (300 caractères au plus). Pour
          "contradicted", la citation montre ce qui se passe réellement. Jamais de coupure (« … », « […] »), jamais
          de mots changés ou ajoutés. "" si "not_found".
        - "retrospective" : true SEULEMENT si le texte raconte ce fait APRÈS COUP, en revenant en arrière dans le
          temps par rapport à ce que le récit venait de raconter (« On se rappelle qu'à huit heures… », « La veille,
          … ») ; sinon false.
        - "retrospective_before" : si "retrospective" vaut true, la clé (A… ou E…) de l'événement raconté AVANT
          celui-ci qui se produit pourtant APRÈS lui dans l'histoire ; sinon "".
        - "corrected_title", "corrected_description", "corrected_agents" : seulement si "contradicted", ce qui se
          passe réellement d'après la citation (titre de 12 mots au plus au présent, description factuelle, noms
          des personnages qui agissent, écrits comme dans le texte). Sinon "", "" et [].
      TEXT

      # Relance unique de la passe de preuves pour les événements dont la citation n'a pas été retrouvée dans le texte.
      EVIDENCE_RETRY = "\n\nAttention : une première vérification de ces événements donnait des citations absentes du texte. " \
                       "Recopie la phrase EXACTE du passage, sans la reformuler ni la résumer ; si aucun passage ne montre " \
                       "l'événement, réponds \"not_found\".".freeze

      def candidate_properties
        {
          title: { type: "string" }, description: { type: "string" },
          type: { type: "string", enum: TYPES },
          characters: {
            type: "array",
            items: {
              type: "object", additionalProperties: false, required: %w[name role],
              properties: { name: { type: "string" }, role: { type: "string", enum: ROLES } }
            }
          },
          place: { type: "string" }, importance: { type: "integer" }, time: { type: "string" }
        }
      end

      def events_schema(extra)
        properties = candidate_properties.merge(extra)
        {
          type: "object", additionalProperties: false, required: %w[events],
          properties: {
            events: {
              type: "array",
              items: { type: "object", additionalProperties: false, required: properties.keys.map(&:to_s),
                       properties: properties }
            }
          }
        }
      end

      def macro_schema = events_schema(key: { type: "string" }, chapter: { type: "integer" })

      def episode_schema = events_schema(known_key: { type: "string" }, episode: { type: "integer" })

      def evidence_schema
        check = {
          key: { type: "string" }, verdict: { type: "string", enum: VERDICTS }, passage: { type: "integer" },
          quote: { type: "string" }, retrospective: { type: "boolean" }, retrospective_before: { type: "string" },
          corrected_title: { type: "string" },
          corrected_description: { type: "string" },
          corrected_agents: { type: "array", items: { type: "string" } }
        }
        {
          type: "object", additionalProperties: false, required: %w[checks],
          properties: {
            checks: {
              type: "array",
              items: { type: "object", additionalProperties: false, required: check.keys.map(&:to_s),
                       properties: check }
            }
          }
        }
      end

      # Empreinte de la couche « événements » : prompts, schémas, réglages et règles Ruby qui changent le résultat.
      def sha256
        settings = RomanAi.config.narrative.events
        Digest::SHA256.hexdigest([settings.prompt_version, EventRegistry::RULES_VERSION, RomanAi.config.narrative.model,
                                  MACRO_SYSTEM, EPISODE_SYSTEM, EVIDENCE_SYSTEM, EVIDENCE_RETRY, macro_schema.to_json,
                                  episode_schema.to_json, evidence_schema.to_json, settings.max_characters,
                                  settings.macro.max_input_chars, settings.macro.events_per_chapter,
                                  settings.evidence.max_passage_chars,
                                  RomanAi.config.narrative.profiles.min_mentions].join("\u0000"))
      end
    end
  end
end
