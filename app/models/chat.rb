class Chat < ApplicationRecord
  belongs_to :book

  has_many :messages, dependent: :destroy
  has_many :artefacts, dependent: :destroy
end
