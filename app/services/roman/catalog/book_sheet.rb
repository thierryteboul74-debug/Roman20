# Roman 2.0 : fiche d'un livre alimentée par le PIPELINE, et passage à l'état « prêt ».
#   - description : synopsis produit par le pipeline (étape 4.5), SANS son dénouement (pas de révélation de
#     la fin sur la fiche). Seulement si la fiche n'a pas déjà une description venue d'ailleurs.
#   - prêt : un livre importé est prêt quand l'enrichissement est passé (Roman::Catalog::Enricher) ET que
#     son graphe est finalisé (pipeline terminé). Appelé à la fin de chacun des deux traitements, qui
#     tournent en parallèle : le second à finir fait basculer le livre.
module Roman
  module Catalog
    module BookSheet
      DESCRIPTION_SOURCE = "roman20:synopsis".freeze
      ENDING = /\n+\s*Dénouement\s*:/

      module_function

      def after_pipeline!(book)
        Book.transaction do
          book.lock!
          description = description_from_pipeline(book)
          provenance = book.metadata.fetch("provenance", {})
          if description && (book.description.blank? || provenance["description"] == DESCRIPTION_SOURCE)
            book.metadata = book.metadata.merge("provenance" => provenance.merge("description" => DESCRIPTION_SOURCE))
            book.update!(description: description)
          end
        end
        refresh_readiness!(book)
      end

      def description_from_pipeline(book)
        corpus = book.corpus_versions.where(status: "sealed").reorder(version: :desc).first
        summary = corpus&.corpus_summaries&.book&.order(id: :desc)&.first
        text = summary&.content.to_s.split(ENDING).first.to_s.strip
        text.presence unless text == Summaries::Summarizer::NO_CONTENT
      end

      def refresh_readiness!(book)
        Book.transaction do
          book.lock!
          next unless book.importing?

          enriched = %w[done failed].include?(book.metadata.dig("import", "enrichment"))
          pipeline_done = book.graph_versions.where(status: "finalized").exists?
          next unless enriched && pipeline_done && book.description.present?

          import = book.metadata["import"].merge("state" => "ready", "ready_at" => Time.current.iso8601)
          book.update!(metadata: book.metadata.merge("import" => import))
        end
        book
      end
    end
  end
end
