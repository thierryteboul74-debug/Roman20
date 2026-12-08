# Réception d'un export dans cette base : le livre d'arrivée puis l'import, dans UNE transaction (un import refusé
# ne laisse pas de fiche orpheline). Utilisé par roman:import / roman:import_all et par Roman::ImportBookJob.
#   Roman::Transfer::Receiver.call(path: "…roman.json.gz")                 # livre retrouvé ou créé
#   Roman::Transfer::Receiver.call(path: "…", book_id: 3, activate: :always) # livre imposé, graphe mis en service
# Livre d'arrivée : book_id s'il est donné ; sinon celui du même PDF, sinon du même titre (Transfer::BookSheet),
# sinon il est créé depuis la fiche de l'export.
module Roman
  module Transfer
    module Receiver
      module_function

      def call(path:, book_id: nil, activate: :auto, log: ->(_msg) {})
        data = Transfer.read(path)
        ActiveRecord::Base.transaction do
          book = book_for(data, book_id)
          Importer.call(data: data, book: book, activate: activate, log: log)
        end
      end

      def book_for(data, book_id)
        return Book.find(book_id) if book_id.present?

        if data["book"]
          BookSheet.find_or_create!(data["book"], source_sha256: data.dig("tables", "corpus_versions", 0, "source_sha256"))
        else
          title = data.dig("source", "book_title")
          BookSheet.find_by_title(title) or
            raise Error, "aucun livre « #{title} » dans cette base (ancien export) : préciser BOOK_ID"
        end
      end
    end
  end
end
