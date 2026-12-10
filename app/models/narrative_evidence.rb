# Preuve d'un élément du Narrative Backbone : citation EXACTE d'un micro-chunk, localisée par Ruby (start_char,
# end_char), comme relation_evidences. verdict : supported (le texte confirme) ou contradicted (le texte dément
# la version des résumés ; l'événement a alors été corrigé ou rejeté). Un résumé n'est jamais une preuve.
class NarrativeEvidence < ApplicationRecord
  include LockedWithParentVersion

  locked_by :narrative_backbone

  VERDICTS = %w[supported contradicted].freeze

  belongs_to :narrative_backbone
  belongs_to :corpus_version
  belongs_to :narrative_event
  belongs_to :chunk
  belongs_to :llm_call, optional: true

  validates :verdict, inclusion: { in: VERDICTS }
end
