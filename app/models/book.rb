class Book < ApplicationRecord
  belongs_to :author

  # Roman 2.0 : corpus versionnés (PDF découpé, embeddings) et graphes de connaissances.
  # Un livre qui a un corpus ne peut pas être supprimé : ces données sont immuables (triggers PostgreSQL).
  has_many :corpus_versions, -> { order(:version) }, dependent: :restrict_with_error
  has_many :graph_versions
  has_one :active_graph_version, -> { where(activation_state: "active") }, class_name: "GraphVersion"

  has_many :chats, dependent: :destroy

  has_many :users_books, dependent: :destroy
  has_many :users, through: :users_books

  has_many :book_genres, dependent: :destroy
  has_many :genres, through: :book_genres

  validates :title, presence: true
end
