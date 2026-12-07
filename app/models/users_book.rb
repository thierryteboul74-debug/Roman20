# Ma bibliothèque : lien entre un lecteur et un livre du Catalogue (aucune copie du livre).
class UsersBook < ApplicationRecord
  belongs_to :user
  belongs_to :book

  validates :book_id, uniqueness: { scope: :user_id }
end
