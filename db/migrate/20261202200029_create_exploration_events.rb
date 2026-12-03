# Roman 2.0, étape 5.3 : journal d'EXPLORATION du lecteur dans le graphe (carte du lecteur).
# Une ligne par geste : fiche d'entité ouverte, voisins développés, lien ou passage ouvert, chapitres
# regardés sur la frise, question posée. Strictement personnel (user_id) ; aucun appel IA.
#
# Garanties en base :
#  - insertion seule : une ligne n'est jamais modifiée (trigger exploration_events_guard, ENABLE ALWAYS) ;
#    la SUPPRESSION reste permise (ménage de la base, suppression d'un compte ou d'une conversation) ;
#  - `stable_key` (« character:phileas fogg ») permet de reporter la carte sur un graphe régénéré ;
#  - entité, relation et chunk référencés existent (graphes et corpus ne sont jamais supprimés).
class CreateExplorationEvents < ActiveRecord::Migration[8.1]
  KINDS = %w[entity_opened entity_expanded relation_opened passage_opened chapters_viewed question_asked].freeze

  def up
    create_table :exploration_events do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :book, null: false, foreign_key: true, index: false
      t.references :graph_version, null: false, foreign_key: true
      t.references :chat, foreign_key: { on_delete: :cascade }
      t.references :message, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.references :entity, foreign_key: true
      t.references :relation, foreign_key: true
      t.references :chunk, foreign_key: true, index: false
      t.integer :chapter_from
      t.integer :chapter_to
      t.string :stable_key
      t.jsonb :payload, null: false, default: {}
      t.datetime :created_at, null: false

      t.index %i[user_id book_id created_at]
      t.check_constraint "kind IN (#{KINDS.map { |k| "'#{k}'" }.join(', ')})", name: "exploration_events_kind_values"
      t.check_constraint "chapter_from IS NULL OR chapter_to IS NULL OR chapter_from <= chapter_to",
                         name: "exploration_events_chapter_range"
    end

    execute <<~SQL
      CREATE FUNCTION roman_guard_exploration_event() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'UPDATE' THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = 'roman: exploration_events est en insertion seule (UPDATE interdit)';
        END IF;
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        RETURN NEW;
      END $$;
      CREATE TRIGGER exploration_events_guard BEFORE INSERT OR UPDATE OR DELETE ON exploration_events
        FOR EACH ROW EXECUTE FUNCTION roman_guard_exploration_event();
      ALTER TABLE exploration_events ENABLE ALWAYS TRIGGER exploration_events_guard;
      CREATE TRIGGER exploration_events_no_truncate BEFORE TRUNCATE ON exploration_events
        FOR EACH STATEMENT EXECUTE FUNCTION roman_forbid_truncate();
      ALTER TABLE exploration_events ENABLE ALWAYS TRIGGER exploration_events_no_truncate;
    SQL
  end

  def down
    drop_table :exploration_events
    execute "DROP FUNCTION roman_guard_exploration_event()"
  end
end
