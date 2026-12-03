# Garde applicative (complément des triggers PostgreSQL) : une ligne rattachée à une version
# verrouillée (corpus scellé, graphe finalisé) devient « readonly » côté Rails. save / update /
# destroy lèvent alors ActiveRecord::ReadOnlyRecord avec un message clair, avant même d'atteindre
# la base. Les écritures en masse (insert_all, update_all…) restent bloquées par les triggers.
module LockedWithParentVersion
  extend ActiveSupport::Concern

  included do
    class_attribute :locking_parent, instance_writer: false
  end

  class_methods do
    # Exemple : locked_by :graph_version
    def locked_by(association)
      self.locking_parent = association
    end
  end

  def readonly?
    super || (persisted? && public_send(locking_parent)&.locked?)
  end
end
