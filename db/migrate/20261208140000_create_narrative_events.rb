# Narrative Backbone, phase WI-1b : registre des événements (docs/NARRATIVE_BACKBONE_PHASE0.md, § 4.1 et § 6.1) —
# validée par le porteur du projet le 2026-12-08.
#
# Trois tables filles de narrative_backbones, gelées avec leur backbone (garde roman_guard_narrative_child, créée
# en WI-1a) :
#  - narrative_events       : un événement du récit, ancré sur un chapitre et un épisode (chunk macro) du corpus
#    du backbone. Deux ordres : narrative_order (ordre du récit) et story_order (ordre chronologique de
#    l'histoire) ; ils diffèrent pour une analepse.
#    validation_status : proposed (aucune preuve trouvée dans le texte), verified (au moins une citation qui le
#    confirme), rejected (contredit par le texte : conservé pour la traçabilité, jamais présenté), human_validated.
#    sources : d'où vient l'événement (résumés, passe, version d'avant correction, noms non résolus dans le graphe).
#    branching_* : remplis en WI-4 (Branching Potential).
#  - narrative_participants : les entités du graphe du backbone impliquées dans un événement, avec leur rôle.
#  - narrative_evidences    : citations EXACTES localisées dans un micro-chunk (même contrôle que
#    relation_evidences). Un résumé n'est pas une preuve : seule une citation du texte en est une.
#
# Écarts au § 6.1, validés : les preuves portent une vraie clé étrangère (narrative_event_id ; narrative_link_id
# et narrative_arc_id viendront en WI-2 et WI-3, avec un CHECK « une seule cible ») au lieu d'un couple
# polymorphe ; preuves textuelles uniquement (l'origine « résumé » est notée dans narrative_events.sources).
class CreateNarrativeEvents < ActiveRecord::Migration[8.1]
  EVENT_TYPES = %w[decision encounter revelation conflict journey obstacle action state resolution].freeze
  STATUSES = %w[proposed verified rejected human_validated].freeze
  ROLES = %w[agent patient witness location object].freeze
  VERDICTS = %w[supported contradicted].freeze
  TABLES = %w[narrative_events narrative_participants narrative_evidences].freeze

  def up
    # Cible des clés composites : un événement et ses preuves appartiennent au corpus de leur backbone.
    add_index :narrative_backbones, %i[id corpus_version_id], unique: true

    create_table :narrative_events do |t|
      t.bigint :narrative_backbone_id, null: false
      t.bigint :corpus_version_id, null: false
      t.string :stable_key, null: false
      t.string :title, null: false
      t.text :description, null: false
      t.string :event_type, null: false
      t.bigint :chapter_id, null: false
      t.bigint :episode_chunk_id
      t.string :episode_chunk_level, null: false, default: "macro"
      t.integer :narrative_order, null: false
      t.integer :story_order, null: false
      t.string :story_time_label
      t.integer :importance, limit: 2, null: false
      t.integer :confidence, limit: 2, null: false
      t.string :validation_status, null: false, default: "proposed"
      t.jsonb :sources, null: false, default: {}
      t.decimal :branching_score, precision: 6, scale: 2
      t.jsonb :branching_factors, null: false, default: {}
      t.timestamps

      t.index %i[narrative_backbone_id stable_key], unique: true
      t.index %i[narrative_backbone_id narrative_order], unique: true
      t.index %i[narrative_backbone_id story_order], unique: true
      t.index %i[id narrative_backbone_id], unique: true # cible des clés composites des participants et preuves
      t.index :chapter_id
      t.index :episode_chunk_id

      t.check_constraint "stable_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND char_length(stable_key) <= 80",
                         name: "narrative_events_stable_key_format"
      t.check_constraint "char_length(btrim(title)) BETWEEN 3 AND 200", name: "narrative_events_title_length"
      t.check_constraint "char_length(btrim(description)) BETWEEN 3 AND 1500",
                         name: "narrative_events_description_length"
      t.check_constraint "event_type IN (#{quoted(EVENT_TYPES)})", name: "narrative_events_type_values"
      t.check_constraint "episode_chunk_level = 'macro'", name: "narrative_events_episode_is_macro"
      t.check_constraint "narrative_order >= 1 AND story_order >= 1", name: "narrative_events_orders_positive"
      t.check_constraint "story_time_label IS NULL OR char_length(story_time_label) <= 120",
                         name: "narrative_events_time_label_length"
      t.check_constraint "importance BETWEEN 1 AND 5", name: "narrative_events_importance_range"
      t.check_constraint "confidence BETWEEN 0 AND 100", name: "narrative_events_confidence_range"
      t.check_constraint "validation_status IN (#{quoted(STATUSES)})", name: "narrative_events_status_values"
    end

    add_foreign_key :narrative_events, :narrative_backbones,
                    column: %i[narrative_backbone_id corpus_version_id], primary_key: %i[id corpus_version_id],
                    name: "fk_narrative_events_backbone"
    add_foreign_key :narrative_events, :chapters,
                    column: %i[corpus_version_id chapter_id], primary_key: %i[corpus_version_id id],
                    name: "fk_narrative_events_chapter"
    add_foreign_key :narrative_events, :chunks,
                    column: %i[corpus_version_id episode_chunk_id episode_chunk_level],
                    primary_key: %i[corpus_version_id id level], name: "fk_narrative_events_episode"

    create_table :narrative_participants do |t|
      t.bigint :narrative_backbone_id, null: false
      t.bigint :narrative_event_id, null: false
      t.bigint :graph_version_id, null: false
      t.bigint :entity_id, null: false
      t.string :role, null: false
      t.timestamps

      t.index %i[narrative_event_id entity_id role], unique: true
      t.index %i[graph_version_id entity_id]
      t.index :narrative_backbone_id

      t.check_constraint "role IN (#{quoted(ROLES)})", name: "narrative_participants_role_values"
    end

    add_foreign_key :narrative_participants, :narrative_events,
                    column: %i[narrative_event_id narrative_backbone_id], primary_key: %i[id narrative_backbone_id],
                    name: "fk_narrative_participants_event"
    add_foreign_key :narrative_participants, :narrative_backbones,
                    column: %i[narrative_backbone_id graph_version_id], primary_key: %i[id graph_version_id],
                    name: "fk_narrative_participants_backbone"
    add_foreign_key :narrative_participants, :entities,
                    column: %i[graph_version_id entity_id], primary_key: %i[graph_version_id id],
                    name: "fk_narrative_participants_entity"

    create_table :narrative_evidences do |t|
      t.bigint :narrative_backbone_id, null: false
      t.bigint :corpus_version_id, null: false
      t.bigint :narrative_event_id, null: false
      t.bigint :chunk_id, null: false
      t.string :chunk_level, null: false, default: "micro"
      t.text :quote, null: false
      t.integer :start_char, null: false
      t.integer :end_char, null: false
      t.string :verdict, null: false
      t.bigint :llm_call_id
      t.timestamps

      t.index %i[narrative_event_id chunk_id start_char], unique: true
      t.index :narrative_backbone_id
      t.index :chunk_id
      t.index :llm_call_id

      t.check_constraint "chunk_level = 'micro'", name: "narrative_evidences_chunk_is_micro"
      t.check_constraint "start_char >= 0 AND end_char > start_char AND end_char - start_char = char_length(quote)",
                         name: "narrative_evidences_offsets"
      t.check_constraint "verdict IN (#{quoted(VERDICTS)})", name: "narrative_evidences_verdict_values"
    end

    add_foreign_key :narrative_evidences, :narrative_backbones,
                    column: %i[narrative_backbone_id corpus_version_id], primary_key: %i[id corpus_version_id],
                    name: "fk_narrative_evidences_backbone"
    add_foreign_key :narrative_evidences, :narrative_events,
                    column: %i[narrative_event_id narrative_backbone_id], primary_key: %i[id narrative_backbone_id],
                    name: "fk_narrative_evidences_event"
    add_foreign_key :narrative_evidences, :chunks,
                    column: %i[corpus_version_id chunk_id chunk_level], primary_key: %i[corpus_version_id id level],
                    name: "fk_narrative_evidences_chunk"
    add_foreign_key :narrative_evidences, :llm_calls, name: "fk_narrative_evidences_llm_call"

    TABLES.each do |table|
      execute <<~SQL
        CREATE TRIGGER #{table}_guard BEFORE INSERT OR UPDATE OR DELETE ON #{table}
          FOR EACH ROW EXECUTE FUNCTION roman_guard_narrative_child();
        CREATE TRIGGER #{table}_no_truncate BEFORE TRUNCATE ON #{table}
          FOR EACH STATEMENT EXECUTE FUNCTION roman_forbid_truncate();
        ALTER TABLE #{table} ENABLE ALWAYS TRIGGER #{table}_guard;
        ALTER TABLE #{table} ENABLE ALWAYS TRIGGER #{table}_no_truncate;
      SQL
    end
  end

  def down
    drop_table :narrative_evidences
    drop_table :narrative_participants
    drop_table :narrative_events
    remove_index :narrative_backbones, %i[id corpus_version_id]
  end

  private

  def quoted(values) = values.map { |value| "'#{value}'" }.join(", ")
end
