# Roman 2.0 : complète la fiche d'un livre importé (titre confirmé, auteur, couverture, année) en parallèle
# du pipeline. Sources injoignables : nouvel essai, puis fiche conservée telle que lue dans le PDF.
module Roman
  class EnrichBookJob < ApplicationJob
    queue_as :default

    retry_on Roman::Catalog::Http::Error, wait: :polynomially_longer, attempts: 4 do |job, error|
      book = Book.find_by(id: job.arguments.first)
      Roman::Catalog::Enricher.mark_failed!(book, error.message) if book
    end

    def perform(book_id, force = false)
      book = Book.find_by(id: book_id)
      Roman::Catalog::Enricher.call(book, force: force) if book
    end
  end
end
