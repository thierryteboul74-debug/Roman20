# Réponse du chatbot conservée en entier (étape 5.3) : trace complète ET cache partagé entre lecteurs.
# Contenu figé en base ; seuls les compteurs, les avis et `revoked_at` (retrait du partage) évoluent.
# La question d'origine n'est jamais montrée à un autre lecteur.
class AnswerRecord < ApplicationRecord
  has_neighbors :question_embedding

  belongs_to :book
  belongs_to :graph_version
  belongs_to :corpus_version
  belongs_to :origin_message, class_name: "Message", optional: true
  has_many :uses, class_name: "AnswerRecordUse", dependent: :delete_all

  # Réponses servables à d'autres lecteurs pour un graphe, un prompt et une portée de lecture donnés.
  scope :servable, lambda { |graph, prompt_sha256, reading_limit = nil|
    where(graph_version_id: graph.id, answer_prompt_sha256: prompt_sha256, reading_limit_chapter: reading_limit,
          shareable: true, revoked_at: nil)
  }

  def revoked? = revoked_at.present?

  # Avis d'un lecteur : 👍 / 👎 (ou retrait de son avis). Une réponse trop mal notée est retirée du partage.
  def apply_feedback!(previous, value)
    with_lock do
      self.feedback_up += (value == 1 ? 1 : 0) - (previous == 1 ? 1 : 0)
      self.feedback_down += (value == -1 ? 1 : 0) - (previous == -1 ? 1 : 0)
      threshold = RomanAi.config.answer_cache.revoke_after_down.to_i
      self.revoked_at ||= Time.current if threshold.positive? && feedback_down >= threshold && feedback_down > feedback_up
      save!
    end
  end
end
