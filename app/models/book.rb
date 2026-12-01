class Book < ApplicationRecord
  belongs_to :author

  has_many :chats, dependent: :destroy

  has_many :users_books, dependent: :destroy
  has_many :users, through: :users_books

  has_many :book_genres, dependent: :destroy
  has_many :genres, through: :book_genres

  validates :title, presence: true
end
