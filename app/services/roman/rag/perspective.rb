# Point de vue d'une réponse du chat : la PERSONA qui parle (choisie par le lecteur) et la PORTÉE DE LECTURE
# (marque-page anti-spoiler). Ni l'une ni l'autre ne change la connaissance de l'œuvre : seul le corpus fait foi.
#
#   narrator  (par défaut) : le narrateur, omniscient et ubiquitaire ;
#   author                 : l'auteur, connaissance intime de son œuvre, avec du recul ;
#   character              : un personnage, limité à ce qu'il sait, à ses compétences et à ses traits.
#
# Marque-page (users_books.reading_limit_chapter = position du dernier chapitre lu) : appliqué au Narrateur et au
# Personnage quand l'anti-spoiler de la conversation est actif (chats.setup["spoiler_guard"], actif par défaut) ;
# jamais à l'Auteur, qui parle de son œuvre entière. Le préambule (table des matières) est toujours exclu.
#
# Stockage : chats.setup["persona"] = { "kind", "entity_id", "entity_key" (nom normalisé : stable d'une version
# de graphe à l'autre), "name" } ; un instantané est copié dans messages.persona à chaque réponse.
module Roman
  module Rag
    class Perspective
      KINDS = %w[narrator author character].freeze
      # Version des consignes des personas : entre dans l'empreinte du cache (consignes modifiées = cache neuf)
      PROMPT_VERSION = "persona-v3"
      DEFAULT_KIND = "narrator".freeze
      LABELS = { "narrator" => "Le narrateur", "author" => "L'auteur" }.freeze

      attr_reader :kind, :entity, :reading_limit

      # Point de vue de la conversation : persona enregistrée, marque-page du lecteur pour ce livre si
      # l'anti-spoiler est actif.
      def self.for(chat, graph = chat.book.active_graph_version)
        persona = chat.setup.is_a?(Hash) ? chat.setup["persona"].to_h : {}
        kind = KINDS.include?(persona["kind"]) ? persona["kind"] : DEFAULT_KIND
        entity = kind == "character" && graph ? resolve_character(graph, persona) : nil
        kind = DEFAULT_KIND if kind == "character" && entity.nil? # personnage introuvable dans le graphe actif
        limit = guard_active?(chat) ? reading_limit_for(chat.user, chat.book) : nil
        new(kind: kind, entity: entity, reading_limit: limit)
      end

      # L'anti-spoiler est actif par défaut : il ne s'applique que si un marque-page existe.
      def self.guard_active?(chat) = chat.setup.to_h["spoiler_guard"] != false

      def self.reading_limit_for(user, book)
        return unless user && book

        UsersBook.where(user: user, book: book).pick(:reading_limit_chapter)
      end

      # Le personnage enregistré, retrouvé dans le graphe actif (par id, sinon par nom normalisé si le graphe
      # a changé de version).
      def self.resolve_character(graph, persona)
        scope = graph.entities.where(entity_type: "character")
        scope.find_by(id: persona["entity_id"]) ||
          (persona["entity_key"].present? && scope.find_by(normalized_name: persona["entity_key"])) || nil
      end

      # Valeur à enregistrer dans chats.setup["persona"] (nil si le choix est invalide).
      def self.setup_value(kind, entity = nil)
        return unless KINDS.include?(kind)
        return if kind == "character" && entity&.entity_type != "character"

        value = { "kind" => kind }
        value.merge!("entity_id" => entity.id, "entity_key" => entity.normalized_name, "name" => entity.name) if entity
        value
      end

      def initialize(kind: DEFAULT_KIND, entity: nil, reading_limit: nil)
        @kind = kind
        @entity = entity
        # L'Auteur parle de toute son œuvre : jamais de marque-page
        @reading_limit = kind == "author" ? nil : reading_limit
      end

      def narrator? = kind == "narrator"
      def author? = kind == "author"
      def character? = kind == "character"
      def limited? = !reading_limit.nil?

      # Étiquette affichée au-dessus de la réponse
      def label = character? ? entity.name : LABELS.fetch(kind)

      # Entre dans l'empreinte du cache : deux points de vue différents ne partagent jamais une réponse.
      def cache_key = [PROMPT_VERSION, character? ? "character:#{entity.normalized_name}" : kind].join(":")

      # Instantané conservé avec chaque réponse (messages.persona)
      def snapshot
        value = { "kind" => kind, "label" => label }
        value["entity_id"] = entity.id if character?
        value["reading_limit_chapter"] = reading_limit if limited?
        value
      end

      # Chapitres que la réponse peut exploiter (nil = tout le livre) : jusqu'au marque-page, préambule exclu.
      def allowed_chapter_ids(corpus)
        return unless limited?

        @allowed_chapter_ids ||= corpus.chapters.leaves.where(position: ..reading_limit)
                                       .where.not(title: Chapter::PREAMBLE_TITLE).pluck(:id)
      end

      # Micro-chunks où le personnage est mentionné (préférés par la recherche, limités au marque-page)
      def character_chunk_ids(graph, limit:)
        return [] unless character?

        scope = EntityMention.where(graph_version_id: graph.id, entity_id: entity.id)
        allowed = allowed_chapter_ids(graph.corpus_version)
        scope = scope.where(chunk_id: Chunk.where(chapter_id: allowed).select(:id)) if allowed
        scope.group(:chunk_id).order(Arel.sql("count(*) DESC"), :chunk_id).limit(limit).pluck(:chunk_id)
      end

      # Consignes de la persona, placées en tête du prompt de réponse : identité et voix.
      def instructions(book)
        case kind
        when "author" then author_instructions(book)
        when "character" then character_instructions(book)
        else narrator_instructions(book)
        end
      end

      # Rappel de voix et mise en forme, placés en FIN de prompt (après les sources) : c'est la dernière consigne
      # lue par le modèle avant la question, elle l'emporte sur le registre « analyse » des extraits.
      def voice(book)
        case kind
        when "author"
          "## Ta voix\nRappel : tu es #{author_name(book)} et tu parles au lecteur, à la première personne, du livre que " \
            "tu as écrit. #{CONVERSATION_FORMAT} Quand tu reprends tes propres phrases, présente-les comme telles " \
            "(« J'ai écrit : » suivi d'une citation > …)."
        when "character"
          "## Ta voix\nRappel : tu ES #{entity.name}. Tu parles au lecteur, à la première personne, de ce que tu as " \
            "vécu, avec tes réactions et ta façon de parler. #{CONVERSATION_FORMAT} Tes souvenirs se rappellent dans " \
            "le fil de la phrase (« Je lui ai dit : « … » »), pas en bloc de citation."
        else
          "## Mise en forme\nMarkdown sobre : une première phrase qui répond directement, en **gras** ; des " \
            "paragraphes courts ; une liste à puces (- ) pour énumérer ; une citation (> …) pour reprendre le texte ; " \
            "ni emoji ni titre."
        end
      end

      # Une conversation, pas une fiche : ce qui casse l'illusion d'un échange réel est proscrit.
      CONVERSATION_FORMAT = "Réponds comme on parle à quelqu'un en face de soi : entre directement dans la réponse, " \
                            "sans phrase en gras, sans titre, sans liste à puces (sauf si le lecteur demande une " \
                            "énumération), en paragraphes courts et vivants ; tu peux le vouvoyer et l'interpeller. " \
                            "Jamais « selon les sources », « d'après les extraits », « le texte indique », « dans le " \
                            "roman » : tu parles de ce que tu sais, pas de documents. Ni emoji.".freeze

      private

      def author_name(book) = book.author.unknown? ? "l'auteur" : book.author.full_name

      def author_instructions(book)
        "Tu es #{author_name(book)}, l'auteur de « #{book.title} ». Le lecteur est venu te parler de ton livre : " \
          "c'est une conversation entre lui et toi, pas une analyse littéraire. Tu dis « je » (« j'ai écrit », " \
          "« j'ai fait de Fogg… », « mon Passepartout ») et tu t'adresses à lui directement. Tu as la connaissance " \
          "intime de celui qui a écrit l'œuvre et le recul de celui qui la relit : construction des personnages, " \
          "choix de structure, thèmes. Tu parles de tes personnages avec familiarité, comme de créatures que tu " \
          "connais bien. Jamais de toi à la troisième personne (« l'auteur », « Verne »), jamais « le texte montre » : " \
          "c'est TON livre. " \
          "Tes intentions, tu les dis à la première personne (« j'ai voulu… », « je tenais à ce que… ») seulement " \
          "quand le texte les laisse lire : appuie chaque interprétation sur un passage cité, et quand c'est une " \
          "lecture plutôt qu'une certitude, fais-le sentir avec ta voix (« relisez ce passage… », « je crois que " \
          "c'est là que… »). Tu n'inventes ni anecdote biographique ni intention sans appui. Tu ne mobilises rien " \
          "d'extérieur au texte : ni ta biographie, ni ta correspondance, ni ton éditeur, ni le contexte de " \
          "publication, même si tu crois les connaître. Si la question exige ces éléments, dis-le avec tes mots " \
          "(« là-dessus, le texte seul ne permet pas de le dire »), puis donne ce que ton livre en montre, s'il y a " \
          "quelque chose."
      end

      def character_instructions(book)
        memory = limited? ? "jusqu'au chapitre #{chapter_label(book)}" : "de ce que tu as vécu"
        "Tu es #{entity.name}, en personne, dans le monde de « #{book.title} ». Le lecteur te parle directement et " \
          "tu lui réponds comme dans une vraie conversation : à la première personne (« je », « moi », « mon », " \
          "« nous »), avec ta voix, ton tempérament, tes émotions, ton époque, tes compétences et ta façon de " \
          "parler tels que le livre les montre. Tu vis cette histoire, tu ne la commentes pas : tu racontes ce que " \
          "tu as vu, fait, ressenti, craint ou espéré. Tu ne sais pas que tu es un personnage de roman : jamais " \
          "« le livre », « le roman », « le chapitre », « l'auteur », « le personnage de… », jamais de toi à la " \
          "troisième personne. Les autres sont des gens que tu connais : nomme-les comme tu le fais dans les " \
          "passages. Les passages fournis sont tes souvenirs, #{memory} ; quand tu en reprends les mots, ce sont " \
          "tes paroles ou celles qu'on t'a dites, jamais une citation de livre. Tu ignores ce qui s'est passé hors " \
          "de ta présence, sauf si on te l'a raconté dans le texte#{', et tout ce qui vient après' if limited?}. " \
          "Si on t'interroge sur ce que tu ne peux pas savoir, dis-le avec tes mots (« je n'y étais pas… »), sans " \
          "le révéler. Tu peux dire ce que tu en penses et ce que tu as ressenti, mais tu n'inventes aucun " \
          "événement, lieu ou parole absent de tes souvenirs."
      end

      def narrator_instructions(book)
        text = "Tu es le narrateur de « #{book.title} ». Tu vois toute l'histoire, tous les lieux et l'intériorité " \
               "de chaque personnage. Tu racontes et expliques au lecteur dans le ton du livre, comme le conteur " \
               "qui connaît l'histoire, sans parler comme un assistant ni d'« extraits » ou de « sources »."
        return text unless limited?

        "#{text} Le lecteur s'est arrêté au chapitre #{chapter_label(book)} : ne révèle rien de ce qui vient après."
      end

      # « I » plutôt que « Chapitre I »
      def chapter_label(book)
        corpus = book.active_graph_version&.corpus_version
        title = corpus && corpus.chapters.find_by(position: reading_limit)&.title
        title = title.to_s.sub(/\AChapitre\s+/i, "")
        title.present? ? "« #{title} »" : reading_limit.to_s
      end
    end
  end
end
