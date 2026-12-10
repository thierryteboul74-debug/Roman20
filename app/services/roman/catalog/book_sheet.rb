# Roman 2.0 : fiche publique du livre et passage à l'état « prêt ».
# La description publique est générée à partir du synopsis interne,
# sans révéler le dénouement ni les événements majeurs de l'intrigue.

module Roman
  module Catalog
    module BookSheet
      DESCRIPTION_SOURCE = "roman20:public_description".freeze
      LEGACY_DESCRIPTION_SOURCE = "roman20:synopsis".freeze

      module_function

      def after_pipeline!(book)
        book.reload

        if description_needed?(book)
          description = description_from_pipeline(book)

          if description.present?
            Book.transaction do
              book.lock!

              if description_needed?(book)
                provenance = book.metadata.fetch("provenance", {})

                book.update!(
                  description: description,
                  metadata: book.metadata.merge(
                    "provenance" => provenance.merge(
                      "description" => DESCRIPTION_SOURCE
                    )
                  )
                )
              end
            end
          end
        end

        classify_genres(book)
        refresh_readiness!(book)
      end

      # Genres pour les filtres de la bibliothèque. Facultatif : un échec ne bloque pas le passage à « prêt ».
      def classify_genres(book)
        GenreClassifier.call(book)
      rescue StandardError => e
        Rails.logger.warn("[Roman::Catalog] Genres non attribués au livre #{book.id} : #{e.message}")
        nil
      end

      def description_needed?(book)
        source = book.metadata.dig("provenance", "description")

        book.description.blank? ||
          source == LEGACY_DESCRIPTION_SOURCE
      end

      def description_from_pipeline(book)
        DescriptionGenerator.call(book)
      end

      def refresh_readiness!(book)
        Book.transaction do
          book.lock!
          next unless book.importing?

          enriched = %w[done failed].include?(
            book.metadata.dig("import", "enrichment")
          )

          pipeline_done = book.graph_versions
                              .where(status: "finalized")
                              .exists?

          next unless enriched &&
                      pipeline_done &&
                      book.description.present?

          import = book.metadata["import"].merge(
            "state" => "ready",
            "ready_at" => Time.current.iso8601
          )

          book.update!(
            metadata: book.metadata.merge("import" => import)
          )
        end

        book
      end
    end
  end
end
