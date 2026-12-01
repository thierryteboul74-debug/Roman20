class Message < ApplicationRecord
  ROLES = %w[user assistant].freeze

  belongs_to :chat

  validates :content, presence: true
  validates :role, inclusion: { in: ROLES }
end
