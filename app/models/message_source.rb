# Source (passage, fait du graphe ou résumé) utilisée pour construire une réponse du chatbot.
class MessageSource < ApplicationRecord
  belongs_to :book
  belongs_to :chat
  belongs_to :message
  belongs_to :graph_version
  belongs_to :corpus_version
  belongs_to :chunk, optional: true
  belongs_to :relation, optional: true
  belongs_to :corpus_summary, optional: true

  validates :source_type, inclusion: { in: %w[chunk relation summary] }

  before_validation do
    self.chat_id ||= message&.chat_id
    self.book_id ||= chat&.book_id
    self.corpus_version_id ||= graph_version&.corpus_version_id
  end
end
