# Suppression définitive d'un livre par un administrateur, avec ce qui l'entoure côté lecteurs :
#   1. les lecteurs concernés reçoivent une notification « livre supprimé » ;
#   2. la demande de suppression en attente, s'il y en a une, est close (statut « deleted »).
# Le livre lui-même est effacé par Roman::BookPurge. Tout se passe dans une seule transaction :
# si la suppression est refusée (traitement en cours), personne n'est prévenu.
class BookDeletion
  def self.call(book, admin:) = new(book, admin).call

  def initialize(book, admin)
    @book = book
    @admin = admin
  end

  def call
    # À relever AVANT la suppression : les liens users_books disparaissent avec le livre
    request = book.deletion_requests.pending.first
    readers = recipients(request)
    title = book.title
    author = book.author&.full_name

    ActiveRecord::Base.transaction do
      Roman::BookPurge.call(book)
      readers.each do |reader|
        Notification.create!(user: reader, kind: "book_deleted", book_title: title, book_author: author)
      end
      request&.mark_deleted!(admin)
    end
  end

  private

  attr_reader :book, :admin

  # Les lecteurs qui ont le livre dans leur bibliothèque, et celui qui a demandé la suppression
  # (il peut ne pas l'avoir ajouté). L'administrateur qui supprime n'est pas prévenu : il le sait.
  def recipients(request)
    ids = book.users_books.pluck(:user_id)
    ids << request.user_id if request
    User.where(id: ids.uniq - [admin.id]).to_a
  end
end
