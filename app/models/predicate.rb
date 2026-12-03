# Vocabulaire fermé des types de relations (commun à tous les livres).
class Predicate < ApplicationRecord
  CATEGORIES = %w[spatial social action possession other].freeze

  has_many :relations, dependent: :restrict_with_error

  scope :active, -> { where(active: true) }

  validates :code, presence: true, uniqueness: true
  validates :category, inclusion: { in: CATEGORIES }
end
