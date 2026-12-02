# Apparition d'une entité dans un micro-chunk, avec sa provenance (l'extraction).
class EntityMention < ApplicationRecord
  include LockedWithParentVersion

  locked_by :graph_version

  belongs_to :graph_version
  belongs_to :entity
  belongs_to :chunk_extraction
  belongs_to :chunk
end
