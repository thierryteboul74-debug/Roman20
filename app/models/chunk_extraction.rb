# Extraction du graphe pour UN micro-chunk dans UNE version de graphe (gelée avec elle).
class ChunkExtraction < ApplicationRecord
  include LockedWithParentVersion

  locked_by :graph_version

  STATUSES = %w[pending processing succeeded skipped failed].freeze

  belongs_to :graph_version
  belongs_to :corpus_version
  belongs_to :pipeline_run
  belongs_to :chunk
  belongs_to :llm_call, optional: true
  has_many :entity_mentions
  has_many :relation_evidences

  validates :status, inclusion: { in: STATUSES }

  before_validation :copy_graph_context

  private

  # corpus_version_id et pipeline_run_id sont ceux du graphe (la FK composite le vérifie).
  def copy_graph_context
    self.corpus_version_id ||= graph_version&.corpus_version_id
    self.pipeline_run_id ||= graph_version&.pipeline_run_id
  end
end
