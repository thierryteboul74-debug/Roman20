# Roman 2.0 : complète la fiche d'un livre importé à partir des sources bibliographiques (Open Library).
# Tourne en parallèle du pipeline (Roman::EnrichBookJob). Enregistre, pour chaque champ, sa provenance,
# ainsi que la couverture vérifiée (source, dimensions, qualité) et un niveau de confiance global.
#   title, auteur      : confirmés par Open Library ; à défaut, ceux lus dans le PDF sont conservés.
#   image, publication_year : de la MÊME édition (celle de la couverture retenue) ; sinon nil.
#                        Sans couverture Open Library valable (ou source injoignable) : illustration de la
#                        1re page du PDF (Roman::Catalog::PdfCover), sans année (aucune édition identifiée).
#   page_number        : nombre de pages du PDF (décision projet : cohérent avec le contenu analysé).
#   description        : synopsis du pipeline (Roman::Catalog::BookSheet).
#   awards             : aucune source fiable sans clé d'API -> jamais inventé, laissé vide.
# Idempotent : un livre déjà enrichi n'est pas retraité (sauf force: true).
module Roman
  module Catalog
    class Enricher
      def self.call(book, finder: OpenLibrary.new(log: ->(m) { Rails.logger.info("[Roman::Catalog] #{m}") }),
                    force: false)
        new(book, finder).call(force: force)
      end

      # Sources injoignables après plusieurs essais : la fiche garde ce qui a été lu dans le PDF.
      def self.mark_failed!(book, message)
        Book.transaction do
          book.lock!
          import = book.metadata.fetch("import", {}).merge("enrichment" => "failed",
                                                           "enrichment_error" => message.to_s.truncate(300))
          meta = book.metadata.merge("import" => import, "confidence" => "faible")
          attributes = {}
          if book.image.blank? && (cover = PdfCover.fallback_for(book))
            attributes[:image] = cover["url"]
            meta = meta.merge("cover" => cover, "provenance" => meta.fetch("provenance", {}).merge("image" => PdfCover::PROVENANCE))
          end
          book.update!(attributes.merge(metadata: meta))
        end
        BookSheet.refresh_readiness!(book)
      end

      def initialize(book, finder)
        @book = book
        @finder = finder
      end

      def call(force: false)
        import = @book.metadata.fetch("import", {})
        return @book if import["enrichment"] == "done" && !force

        result = @finder.lookup(candidates: import["candidates"].presence || [{ "title" => @book.title, "source" => "book", "score" => 1 }],
                                author_hint: import["author_hint"].presence || (unless @book.author.unknown?
                                                                                  @book.author.full_name
                                                                                end),
                                title_page_text: import["title_page_text"], language: import["language"])
        apply(result)
        discard_unused_pdf_cover
        BookSheet.refresh_readiness!(@book)
      end

      private

      # La couverture extraite du PDF ne sert que de repli : si une autre a été retenue, elle n'est pas gardée.
      def discard_unused_pdf_cover
        @book.pdf_cover.purge_later if @book.pdf_cover.attached? && !PdfCover.current?(@book)
      end

      def apply(result)
        identity, edition, cover = result.values_at("identity", "edition", "cover")
        provenance = @book.metadata.fetch("provenance", {})
        manual_title = manual_field?(provenance, "title")
        manual_author = manual_field?(provenance, "author")
        manual_year = manual_field?(provenance, "publication_year")
        user_cover = @book.custom_cover.attached? || manual_field?(provenance, "image") ||
                     provenance["image"].to_s.start_with?("user:")
        pdf_cover = PdfCover.fallback_for(@book) if !user_cover && cover.nil? && (@book.image.blank? || PdfCover.current?(@book))
        Book.transaction do
          @book.lock!
          attributes = {}
          if identity
            attributes[:title] = identity["title"] unless manual_title
            attributes[:author] = Author.find_or_create_by_full_name!(identity["author"]) unless manual_author
          end
          if !user_cover && cover # couverture et année : même édition ; sans couverture valable, rien n'est remplacé
            attributes[:image] = cover["url"]
            attributes[:publication_year] = edition&.dig("publication_year") unless manual_year
          elsif !user_cover && pdf_cover # repli : illustration du PDF, sans année
            attributes[:image] = pdf_cover["url"]
          elsif edition&.dig("publication_year") && !manual_year
            attributes[:publication_year] = edition["publication_year"]
          end
          @book.update!(attributes.merge(metadata: metadata(identity, edition, cover, pdf_cover, user_cover: user_cover)))
        end
      end

      def manual_field?(provenance, field) = provenance[field].to_s.start_with?("admin:")

      def metadata(identity, edition, cover, pdf_cover = nil, user_cover: false)
        meta = @book.metadata
        import = meta.fetch("import", {}).except("title_page_text") # texte brut du PDF : plus utile une fois identifié
        import = import.merge("enrichment" => "done", "enriched_at" => Time.current.iso8601).except("enrichment_error")
        edition_source = edition && "#{OpenLibrary::SOURCE}:#{edition['key']}"
        existing = meta.fetch("provenance", {})
        provenance = existing.merge(
          "title" => manual_field?(existing, "title") ? existing["title"] : (identity ? OpenLibrary::SOURCE : existing["title"]),
          "author" => manual_field?(existing, "author") ? existing["author"] : (identity ? OpenLibrary::SOURCE : existing["author"]),
          "image" => user_cover ? existing["image"] : ((cover && edition_source) || (pdf_cover && PdfCover::PROVENANCE)),
          "publication_year" => if manual_field?(existing, "publication_year")
                                  existing["publication_year"]
                                else
                                  (cover && edition&.dig("publication_year") && edition_source)
                                end,
          "page_number" => existing["page_number"] || "pdf",
          "awards" => manual_field?(existing, "awards") ? existing["awards"] : nil
        )
        cover_meta = user_cover ? meta["cover"] : (cover || pdf_cover)
        meta.merge("import" => import, "identity" => identity, "edition" => edition, "cover" => cover_meta,
                   "provenance" => provenance, "confidence" => identity&.fetch("confidence") || "faible")
      end
    end
  end
end
