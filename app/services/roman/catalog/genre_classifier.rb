# Roman 2.0 : genres d'un livre, déduits de son synopsis (produit par le pipeline), sans réanalyse du PDF.
#   - Liste FERMÉE (GENRES) : évite les doublons (« SF » / « Science-fiction ») et garde le filtre court.
#   - 1 à 3 genres, choisis uniquement d'après le synopsis fourni (aucune connaissance extérieure).
#   - Idempotent : un livre qui a déjà des genres n'est pas reclassé (sauf force: true) ;
#     des genres saisis par l'admin (provenance « admin: ») ne sont jamais remplacés.
#   - Provenance enregistrée dans metadata["provenance"]["genres"].
module Roman
  module Catalog
    class GenreClassifier
      SOURCE = "roman20:genre_classifier".freeze
      PROMPT_VERSION = "genre_classifier_v2".freeze
      MAX_OUTPUT_TOKENS = 200
      MAX_GENRES = 3

      GENRES = [
        "Aventure",
        "Fantasy",
        "Fantastique",
        "Science-fiction",
        "Policier et thriller",
        "Historique",
        "Jeunesse",
        "Conte philosophique",
        "Humour",
        "Romance",
        "Essai"
      ].freeze

      PROMPT = <<~TEXT.freeze
        Tu classes un livre dans des genres littéraires, à partir de son synopsis.

        ÉTAPE 1 — Fiction ou non-fiction ?
        - Non-fiction (le livre expose, argumente ou retrace des faits réels, sans intrigue ni personnages
          inventés) : réponds uniquement « Essai ».
        - Fiction (récit avec une intrigue et des personnages) : « Essai » est interdit ; passe à l'étape 2.

        ÉTAPE 2 — Genres d'une fiction (choisis uniquement parmi eux) :
        - Aventure : le récit est porté par un voyage, une quête, une expédition ou une fuite pleine de dangers.
        - Fantasy : l'histoire se déroule dans un monde imaginaire doté de ses propres règles (magie, créatures,
          peuples inventés).
        - Fantastique : le surnaturel, l'étrange ou l'absurde surgit dans notre monde ou dans un rêve
          (ce n'est PAS un monde imaginaire complet : dans ce cas, c'est Fantasy).
        - Science-fiction : technologies ou sciences imaginaires, futur, espace, société d'anticipation
          (dont les sociétés post-apocalyptiques et les dystopies).
        - Policier et thriller : l'intrigue repose sur une enquête, un crime, une énigme à résoudre ou un complot.
        - Historique : l'intrigue se déroule à une époque RÉELLE du passé de notre monde, dont le contexte
          historique est central. Jamais pour un monde imaginaire, ni pour une histoire de fiction
          récente ou future.
        - Jeunesse : écrit pour les enfants (ton, personnages et intrigue adaptés au jeune lecteur).
        - Conte philosophique : récit qui sert d'abord à exposer ou à critiquer des idées, souvent avec ironie.
        - Humour : le comique est au cœur du récit.
        - Romance : l'histoire d'amour est l'intrigue principale.

        RÈGLES :
        - Le premier genre est le genre dominant. N'en ajoute un deuxième, puis un troisième, que s'il est
          lui aussi central dans le livre. Un ou deux genres suffisent le plus souvent.
        - En cas de doute sur un genre, ne le retiens pas.
        - Fonde-toi exclusivement sur le synopsis fourni : n'utilise aucune connaissance extérieure sur le livre,
          son auteur ou sa réputation.
      TEXT

      SCHEMA = {
        type: "object",
        additionalProperties: false,
        required: %w[genres],
        properties: {
          genres: { type: "array", items: { type: "string", enum: GENRES } }
        }
      }.freeze

      # Genres incompatibles avec un monde imaginaire ou futur (le modèle les associe parfois malgré la consigne).
      HISTORICAL_EXCLUDED_BY = ["Science-fiction", "Fantasy"].freeze

      # Règles de cohérence, appliquées après le modèle :
      #   - « Essai » (non-fiction) exclut les genres de fiction : il ne reste que lui s'il est dominant ;
      #   - « Jeunesse » est exclusif : un livre pour enfants n'est classé qu'en Jeunesse, même s'il raconte
      #     une aventure (décision du porteur du projet, 10 décembre 2026) ;
      #   - « Historique » (époque réelle du passé) est retiré à côté de Science-fiction ou Fantasy.
      def self.consistent(names)
        return ["Essai"] if names.first == "Essai"

        names -= ["Essai"]
        return ["Jeunesse"] if names.include?("Jeunesse")

        names -= ["Historique"] if names.intersect?(HISTORICAL_EXCLUDED_BY)
        names.first(MAX_GENRES)
      end

      def self.call(book, gateway: Roman::Ai::Gateway.new, force: false)
        new(book, gateway).call(force: force)
      end

      def initialize(book, gateway)
        @book = book
        @gateway = gateway
        @settings = RomanAi.config.summarization
      end

      # Retourne les noms des genres attribués, ou nil si rien n'a été fait.
      def call(force: false)
        return nil if manual?
        return nil if @book.genres.exists? && !force

        summary = synopsis
        return nil unless summary

        names = classify(summary)
        return nil if names.empty?

        assign!(names)
        names
      end

      private

      def manual?
        @book.metadata.to_h.dig("provenance", "genres").to_s.start_with?("admin:")
      end

      def corpus
        @corpus ||= @book.corpus_versions.where(status: "sealed").reorder(version: :desc).first
      end

      def synopsis
        return nil unless corpus

        summary = corpus.corpus_summaries.book.order(id: :desc).first
        return nil if summary&.content.blank? || summary.content == Summaries::Summarizer::NO_CONTENT

        summary
      end

      def classify(summary)
        run = PipelineRun.create!(
          book: @book, corpus_version: corpus, kind: "summarization",
          generation_model: @settings.model, prompt_version: PROMPT_VERSION, prompt_sha256: prompt_sha256,
          chunks_expected: 0, ai_config: RomanAi.snapshot, started_at: Time.current
        )

        parsed, _call = @gateway.complete_json_for_pipeline(
          run: run, purpose: "summary", model: @settings.model, system: PROMPT,
          prompt: "Titre : #{@book.title}\n\nSynopsis :\n#{summary.content}",
          schema: SCHEMA, max_tokens: MAX_OUTPUT_TOKENS,
          idempotency_key: ["pipeline", PROMPT_VERSION, corpus.id, summary.id, SecureRandom.uuid].join(":")
        )
        run.succeed!

        # Le schéma limite déjà les valeurs ; on refiltre par sécurité (modèle sans sortie structurée stricte).
        names = Array(parsed["genres"]).map { |name| name.to_s.strip }.select { |name| GENRES.include?(name) }.uniq
        self.class.consistent(names)
      rescue StandardError => e
        run.fail!(e.message) if run&.persisted? && run.open?
        raise
      end

      def assign!(names)
        Book.transaction do
          @book.lock!
          next if manual? # corrigé par l'admin pendant l'appel

          @book.genres = names.map { |name| Genre.find_or_create_by!(name: name) }
          provenance = @book.metadata.to_h.fetch("provenance", {}).merge("genres" => SOURCE)
          @book.update!(metadata: @book.metadata.to_h.merge("provenance" => provenance))
        end
      end

      def prompt_sha256
        Digest::SHA256.hexdigest([PROMPT_VERSION, @settings.model, PROMPT, SCHEMA.to_json, MAX_OUTPUT_TOKENS].join("\u0000"))
      end
    end
  end
end
