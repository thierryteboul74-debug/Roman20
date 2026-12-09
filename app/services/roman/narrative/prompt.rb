# Prompts et schémas JSON du Narrative Backbone (docs/NARRATIVE_BACKBONE_PHASE0.md).
# Toute modification change l'empreinte du backbone : un nouveau backbone est construit (les réponses déjà payées
# sont rejouées par le cache de Roman::Ai::Gateway quand une requête est identique).
module Roman
  module Narrative
    module Prompt
      module_function

      # WI-1a : fiche d'un personnage pour la carte de l'Explorer. Le roman est souvent célèbre et le modèle le
      # « connaît » : la consigne d'exclusivité des sources est donc répétée, et contrôlée après coup
      # (ProfileWriter#unknown_names).
      PROFILE_SYSTEM = <<~TEXT.freeze
        Tu rédiges la fiche d'un personnage de roman, affichée quand le lecteur clique sur ce personnage dans la
        carte de l'univers du livre.
        Source unique : les éléments fournis (rôle, relations établies dans le texte, extraits des résumés du livre).
        Tu n'ajoutes AUCUNE connaissance extérieure, même si tu crois connaître ce roman ou ce personnage.
        Règles :
        - "summary" : 2 à 4 phrases, 250 à 450 caractères, au présent, en français. Dis qui est le personnage
          (identité, fonction, situation), ce qui le caractérise (traits, motivations) et sa place dans l'histoire
          (ses liens avec les autres personnages).
        - Des faits, pas de commentaire : chaque phrase rapporte ce que les éléments disent du personnage. Aucune
          formule d'analyse ou de remplissage (« illustrant… », « incarne… », « souligne… », « ajoute une
          dimension… », « joue un rôle crucial ») ; aucun trait, sentiment ou motivation absent des éléments.
          Si les éléments sont maigres, deux phrases courtes valent mieux qu'une fiche délayée.
        - Ne cite jamais de numéro ou de titre de chapitre dans "summary".
        - Ne dévoile ni le dénouement ni les révélations de la fin du livre : la fiche peut être lue en cours de
          lecture. Appuie-toi de préférence sur les premiers chapitres où le personnage apparaît.
        - N'emploie que des noms (personnages, lieux, navires, objets) présents dans les éléments fournis, écrits
          comme eux.
        - Pas de formule d'introduction (« Ce personnage est… », « Dans ce roman… »), pas de jugement sur le livre.
        - "role_label" : 2 à 6 mots qui résument sa fonction dans l'histoire (ex. « Domestique du héros »,
          « Détective lancé à sa poursuite »).
        - "used_chapters" : les numéros [ch. N] des éléments sur lesquels la fiche s'appuie réellement.
        - Si les éléments ne suffisent pas à décrire le personnage, renvoie un "summary" vide.
      TEXT

      # Relance unique quand la fiche cite un nom absent des éléments fournis.
      PROFILE_RETRY = "\n\nAttention : une première fiche citait des noms absents des éléments ci-dessus (%<names>s). " \
                      "N'emploie que des noms présents dans ces éléments.".freeze

      def profile_schema
        {
          type: "object", additionalProperties: false, required: %w[summary role_label used_chapters],
          properties: {
            summary: { type: "string" }, role_label: { type: "string" },
            used_chapters: { type: "array", items: { type: "integer" } }
          }
        }
      end

      def profile_sha256
        settings = RomanAi.config.narrative
        Digest::SHA256.hexdigest([settings.profiles.prompt_version, settings.model, PROFILE_SYSTEM, PROFILE_RETRY,
                                  profile_schema.to_json, ProfileWriter::NAME_CHECK_VERSION].join("\u0000"))
      end

      # Empreinte d'un backbone : prompts, modèle, réglages qui changent le résultat, ET résumés servis pour ce
      # corpus (un livre résumé à nouveau reçoit un nouveau backbone, construit sur ses nouveaux résumés).
      # layers : couches construites (Builder.layers) ; avec les seules fiches, l'empreinte est celle de WI-1a.
      def backbone_sha256(corpus, layers = %w[profiles])
        settings = RomanAi.config.narrative
        profiles = settings.profiles
        summaries = Roman::Rag::Retriever
        Digest::SHA256.hexdigest([settings.prompt_version, settings.model, profile_sha256,
                                  profiles.min_mentions, profiles.max_characters, profiles.max_excerpts,
                                  profiles.max_relations, RomanAi.config.retrieval.quality.min_fact_confidence,
                                  summaries.chapter_summaries(corpus).pick(:prompt_sha256),
                                  summaries.macro_summaries(corpus).pick(:prompt_sha256),
                                  *(["events", EventPrompt.sha256] if layers.include?("events")),
                                  *(["branches", BranchPass.sha256] if layers.include?("branches"))].join("\u0000"))
      end
    end
  end
end
