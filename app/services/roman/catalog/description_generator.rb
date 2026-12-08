# Roman 2.0 : génération d'une description publique sans spoilers
# à partir du synopsis existant, sans réanalyse du PDF.

module Roman
  module Catalog
    class DescriptionGenerator
      DESCRIPTION_SOURCE = "roman20:public_description".freeze
      PROMPT_VERSION = "public_description_v3".freeze
      MAX_OUTPUT_TOKENS = 2000

      PROMPT = <<~TEXT.freeze
      Tu es un rédacteur éditorial spécialisé dans la littérature.

      Rédige une présentation du roman d'environ 250 mots,
      destinée à un lecteur qui n'a pas encore commencé sa lecture.

      Respecte impérativement une longueur de 200 à 300 mots.
      Ne dépasse jamais 300 mots.
      Vérifie le nombre de mots avant de retourner la description.

      OBJECTIFS :
      - Immerger le lecteur dans l'univers du roman.
      - Présenter le contexte historique et géographique.
      - Introduire les personnages principaux et leur personnalité.
      - Présenter la situation initiale et l'élément déclencheur.
      - Exposer les enjeux narratifs sans révéler leur résolution.
      - Évoquer les grandes thématiques de l'oeuvre.
      - Donner envie de découvrir le roman.

      STYLE :
      - Français naturel, élégant, fluide et accessible.
      - Ton éditorial digne d'une maison d'édition.
      - Rédaction au présent.
      - Paragraphes équilibrés.
      - Vocabulaire précis et varié.
      - Évite les répétitions, les clichés et les métaphores artificielles.
      - Évite les interprétations psychologiques non justifiées.
      - Ne commence pas systématiquement par le titre du roman.
      - Ne pose aucune question au lecteur.

      PROTECTION CONTRE LES SPOILERS :
      - Limite les événements racontés à la mise en place de l'intrigue.
      - Ne révèle aucun retournement majeur.
      - Ne révèle aucune évolution sentimentale.
      - Ne révèle aucune mort, trahison ou identité cachée.
      - Ne révèle pas le destin des personnages.
      - Ne révèle jamais le dénouement, même indirectement.
      - Évoque les obstacles sans expliquer comment ils sont surmontés.
      - En cas de doute sur un événement, ne le mentionne pas.

      FIABILITÉ :
      - Utilise exclusivement les informations fournies.
      - N'invente aucun fait, lieu, personnage ou événement.
      - N'ajoute aucune connaissance extérieure.

      Retourne uniquement la description demandée,
      sans titre ni commentaire supplémentaire.
      TEXT

      SCHEMA = {
        type: "object",
        additionalProperties: false,
        required: %w[description],
        properties: {
          description: { type: "string" }
        }
      }.freeze

      def self.call(book, gateway: Roman::Ai::Gateway.new)
        new(book, gateway).call
      end

      def initialize(book, gateway)
        @book = book
        @gateway = gateway
        @settings = RomanAi.config.summarization
      end

      def call
        corpus = @book.corpus_versions
                      .where(status: "sealed")
                      .reorder(version: :desc)
                      .first

        return nil unless corpus

        summary = corpus.corpus_summaries
                        .book
                        .order(id: :desc)
                        .first

        return nil if summary&.content.blank?
        return nil if summary.content == Summaries::Summarizer::NO_CONTENT

        if corpus.pipeline_runs.where(
          kind: "summarization",
          status: %w[running paused]
        ).exists?
          raise "Un traitement de résumé est déjà ouvert pour ce corpus."
        end

        run = PipelineRun.create!(
          book: @book,
          corpus_version: corpus,
          kind: "summarization",
          generation_model: @settings.model,
          prompt_version: PROMPT_VERSION,
          prompt_sha256: prompt_sha256,
          chunks_expected: 0,
          ai_config: RomanAi.snapshot,
          started_at: Time.current
        )

        user_prompt = <<~TEXT
          Titre : #{@book.title}
          Auteur : #{@book.author.full_name}

          Synopsis complet :
          #{summary.content}
        TEXT

        parsed, _call = @gateway.complete_json_for_pipeline(
          run: run,
          purpose: "summary",
          model: @settings.model,
          system: PROMPT,
          prompt: user_prompt,
          schema: SCHEMA,
          max_tokens: MAX_OUTPUT_TOKENS,
          idempotency_key: [
            "pipeline",
            PROMPT_VERSION,
            corpus.id,
            summary.id,
            SecureRandom.uuid
          ].join(":")
        )

        description = parsed["description"].to_s.strip

        raise "Description publique vide" if description.blank?

        run.succeed!

        description
      rescue StandardError => e
        run.fail!(e.message) if run&.persisted? && run.open?
        raise
      end

      private

      def prompt_sha256
        Digest::SHA256.hexdigest(
          [
            PROMPT_VERSION,
            @settings.model,
            PROMPT,
            SCHEMA.to_json,
            MAX_OUTPUT_TOKENS
          ].join("\u0000")
        )
      end
    end
  end
end
