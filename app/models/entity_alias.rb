# Forme normalisée sous laquelle une entité est connue. Un même alias peut désigner plusieurs
# entités d'un graphe (is_ambiguous) ; Roman::AliasResolver choisit alors la plus mentionnée.
class EntityAlias < ApplicationRecord
  include LockedWithParentVersion

  locked_by :graph_version

  belongs_to :graph_version
  belongs_to :entity
end
