# Un embranchement proposé au lecteur dans le What If (couche « branches » du Narrative Backbone) : un moment du
# roman (narrative_event) et une question en mots simples (« Et si Fogg avait manqué son train ? »).
# Construit par Roman::Narrative::BranchPass ; gelé avec son backbone (LockedWithParentVersion + trigger
# roman_guard_narrative_child).
class NarrativeBranchPoint < ApplicationRecord
  include LockedWithParentVersion

  locked_by :narrative_backbone

  belongs_to :narrative_backbone
  belongs_to :narrative_event
  belongs_to :llm_call, optional: true

  validates :question, presence: true, length: { maximum: 160 }, format: { with: /\AEt si .+\?\z/ }
  validates :rank, numericality: { only_integer: true, greater_than: 0 }
end
