# Demande de suppression d'un livre du Catalogue (voir la migration CreateDeletionRequests).
# Le lecteur demande, l'administrateur supprime (Roman::BookPurge) ou refuse depuis la page Maintenance.

class DeletionRequest < ApplicationRecord
  # la liste des trois motifs, avec leur nom lisible en français.
  REASONS = {
    "non_exploitable" => "Livre non exploitable",
    "personal_document" => "Document personnel",
    "other" => "Autre"
  }.freeze

  belongs_to :user
  belongs_to :book, optional: true # NULL une fois le livre supprimé
  belongs_to :processed_by, class_name: "User", optional: true
  # donne des méthodes toutes prêtes comme pending?, refused? ou DeletionRequest.pending.
  enum :status, { pending: "pending", deleted: "deleted", refused: "refused" }, default: "pending"

  # copy detail books -> à la création, recopie le titre et l'auteur du livre.
  before_validation :copy_book_details, on: :create
  validates :book, presence: true, on: :create
  validates :book_title, presence: true
  validates :reason, inclusion: { in: REASONS.keys }
  # no_other_pending_request : refuse la demande s'il y en a déjà une en attente pour ce livre, avec un message clair.
  validate :no_other_pending_request, on: :create
  scope :newest_first, -> { order(created_at: :desc) }
  def reason_label = REASONS.fetch(reason)
  # Livre refusé : la demande est close, le livre reste au Catalogue.
  def refuse!(admin)
    update!(status: "refused", processed_by: admin, processed_at: Time.current)
  end
  # Livre supprimé : à appeler après Roman::BookPurge (book_id est alors déjà repassé à NULL).
  def mark_deleted!(admin)
    update!(status: "deleted", processed_by: admin, processed_at: Time.current)
  end

  private

  def copy_book_details
    return unless book
    self.book_title = book.title
    self.book_author = book.author&.full_name
  end
  def no_other_pending_request
    return unless book && DeletionRequest.pending.exists?(book_id: book.id)
    errors.add(:base, "Une demande de suppression est déjà en cours pour ce livre.")
  end

end
