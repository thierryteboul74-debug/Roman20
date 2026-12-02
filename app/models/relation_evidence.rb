# Citation exacte qui prouve une relation, avec sa provenance.
class RelationEvidence < ApplicationRecord
  include LockedWithParentVersion

  locked_by :graph_version

  belongs_to :graph_version
  belongs_to :relation
  belongs_to :chunk_extraction
  belongs_to :chunk

  validates :assertion_type, inclusion: { in: Relation::ASSERTION_TYPES }
end
