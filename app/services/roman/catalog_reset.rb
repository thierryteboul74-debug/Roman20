# Remise à zéro du Catalogue (administrateur, phase MVP) : supprime tous les livres de la base, sauf ceux à garder,
# avec tout ce qui en dépend (Roman::BookPurge : conversations, explorations, corpus, graphes, fiches personnages,
# runs et appels IA). Les comptes et le budget IA restent. Un livre en cours de traitement n'est pas supprimé.
#   Roman::CatalogReset.call(except: [8])          # tâche : bin/rails roman:purge_all_books CONFIRM=1 EXCEPT=8
module Roman
  class CatalogReset
    Result = Struct.new(:deleted, :skipped, keyword_init: true) # titres supprimés ; { titre => raison du refus }

    def self.books(except: []) = Book.where.not(id: except.map(&:to_i)).order(:id)

    def self.call(except: [], log: ->(_msg) {})
      deleted = []
      skipped = {}
      books(except: except).each do |book|
        title = book.title
        BookPurge.call(book)
        deleted << title
        log.call("supprimé : #{title}")
      rescue BookPurge::Refused => e
        skipped[title] = e.message
        log.call("ignoré : #{title} (#{e.message})")
      end
      Result.new(deleted: deleted, skipped: skipped)
    end
  end
end
