# Notification adressée à un lecteur (voir la migration CreateNotifications).
class Notification < ApplicationRecord
  belongs_to :user

  # les deux sortes de notification (livre supprimé, demande refusée).
  enum :kind, { book_deleted: "book_deleted", request_refused: "request_refused" }

  validates :book_title, presence: true

  # les notifications pas encore lues, pour le rond de la navbar.
  scope :unread, -> { where(read_at: nil) }
  scope :newest_first, -> { order(created_at: :desc) }

  def self.mark_all_read!(user)
    where(user_id: user.id).unread.update_all(read_at: Time.current)
  end
end
