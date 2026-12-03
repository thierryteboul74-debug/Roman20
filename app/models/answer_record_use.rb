# Message assistant issu d'une réponse conservée : calculée pour lui (computed) ou réutilisée (reused),
# avec le niveau de correspondance et l'avis 👍 / 👎 du lecteur sur ce message.
class AnswerRecordUse < ApplicationRecord
  belongs_to :answer_record
  belongs_to :chat
  belongs_to :message

  validates :kind, inclusion: { in: %w[computed reused] }
  validates :match_level, inclusion: { in: %w[exact similar] }, allow_nil: true
  validates :feedback, inclusion: { in: [-1, 1] }, allow_nil: true

  before_validation { self.chat_id ||= message&.chat_id }

  def reused? = kind == "reused"

  # value : 1, -1 ou nil (avis retiré).
  def give_feedback!(value)
    transaction do
      answer_record.apply_feedback!(feedback, value)
      update!(feedback: value)
    end
  end
end
