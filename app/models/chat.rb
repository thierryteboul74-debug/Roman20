class Chat < ApplicationRecord
  belongs_to :book
  belongs_to :user

  has_many :messages, dependent: :destroy
  has_many :artefacts, dependent: :destroy
end
