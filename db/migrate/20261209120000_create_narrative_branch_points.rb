# Narrative Backbone, couche « branches » (What If, décision du porteur du projet du 2026-12-09) : les points
# d'embranchement proposés au lecteur, formulés très simplement (« Et si Fogg avait manqué son train ? »).
# Le diagramme de l'arc n'est jamais montré : ces questions sont ce que le lecteur voit du Backbone.
#
# Table fille de narrative_backbones, gelée avec son backbone comme les événements (garde
# roman_guard_narrative_child) : un backbone finalisé ne change plus ; de nouvelles questions font une nouvelle
# version du backbone (les appels déjà payés sont rejoués par le cache de la passerelle).
#  - narrative_event_id : le moment du roman où l'histoire bifurque (un événement de ce backbone) ;
#  - rank               : ordre de présentation (ordre de l'histoire) ;
#  - question           : « Et si … ? », en mots simples ; interest : pourquoi c'est un embranchement fort ;
#  - llm_call_id        : l'appel qui l'a proposé (traçabilité, coût).
class CreateNarrativeBranchPoints < ActiveRecord::Migration[8.1]
  def up
    create_table :narrative_branch_points do |t|
      t.bigint :narrative_backbone_id, null: false
      t.bigint :narrative_event_id, null: false
      t.integer :rank, limit: 2, null: false
      t.string :question, null: false
      t.text :interest
      t.bigint :llm_call_id
      t.timestamps

      t.index %i[narrative_backbone_id rank], unique: true
      t.index %i[narrative_backbone_id narrative_event_id], unique: true
      t.index :llm_call_id

      t.check_constraint "rank >= 1", name: "narrative_branch_points_rank_positive"
      t.check_constraint "question ~ '^Et si .+\\?$' AND char_length(question) <= 160",
                         name: "narrative_branch_points_question_format"
      t.check_constraint "interest IS NULL OR char_length(interest) <= 500",
                         name: "narrative_branch_points_interest_length"
    end

    add_foreign_key :narrative_branch_points, :narrative_events,
                    column: %i[narrative_event_id narrative_backbone_id], primary_key: %i[id narrative_backbone_id],
                    name: "fk_narrative_branch_points_event"
    add_foreign_key :narrative_branch_points, :narrative_backbones, name: "fk_narrative_branch_points_backbone"
    add_foreign_key :narrative_branch_points, :llm_calls, name: "fk_narrative_branch_points_llm_call"

    execute <<~SQL
      CREATE TRIGGER narrative_branch_points_guard BEFORE INSERT OR UPDATE OR DELETE ON narrative_branch_points
        FOR EACH ROW EXECUTE FUNCTION roman_guard_narrative_child();
      CREATE TRIGGER narrative_branch_points_no_truncate BEFORE TRUNCATE ON narrative_branch_points
        FOR EACH STATEMENT EXECUTE FUNCTION roman_forbid_truncate();
      ALTER TABLE narrative_branch_points ENABLE ALWAYS TRIGGER narrative_branch_points_guard;
      ALTER TABLE narrative_branch_points ENABLE ALWAYS TRIGGER narrative_branch_points_no_truncate;
    SQL
  end

  def down
    drop_table :narrative_branch_points
  end
end
