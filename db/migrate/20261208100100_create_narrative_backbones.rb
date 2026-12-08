# Narrative Backbone, phase WI-1a (docs/NARRATIVE_BACKBONE_PHASE0.md, § 6.1) — validée par le porteur du projet
# le 2026-12-08.
#
# `narrative_backbones` : une version de la couche narrative d'un livre, construite par UN run 'narrative_build'
# à partir d'UN graphe finalisé (les entités référencées appartiennent à ce graphe). Même cycle de vie que
# `graph_versions` :
#  - status           : building -> consolidating -> finalized (ou failed / discarded) ;
#  - activation_state : candidate -> active -> archived (-> active) ; un seul backbone actif par livre.
# Une fois finalisé, son contenu est gelé (triggers) ; seule l'activation peut encore changer. Corriger un
# backbone, c'est en construire une nouvelle version : les réponses LLM déjà payées sont rejouées gratuitement
# par le cache de Roman::Ai::Gateway si le prompt n'a pas changé.
#
# `character_profiles` (première couche, WI-1a) : la fiche de 3 à 4 lignes d'un personnage, rédigée UNIQUEMENT
# à partir des données du pipeline (résumés, graphe). Affichée dans la fiche entité de l'Explorer.
#  - spoiler_chapter : position du dernier chapitre dont la fiche utilise le contenu ; avec un marque-page
#    antérieur, l'Explorer affiche à la place le portrait sans IA (Roman::EntityPortrait).
#
# Les couches suivantes (événements, liens causaux, arcs, états) seront des tables filles de narrative_backbones,
# protégées par la même garde roman_guard_narrative_child.
class CreateNarrativeBackbones < ActiveRecord::Migration[8.1]
  def up
    create_table :narrative_backbones do |t|
      t.bigint :book_id, null: false
      t.bigint :corpus_version_id, null: false
      t.bigint :graph_version_id, null: false
      t.bigint :pipeline_run_id, null: false
      t.string :run_kind, null: false, default: "narrative_build"
      t.integer :version, null: false
      t.string :status, null: false, default: "building"
      t.string :activation_state, null: false, default: "candidate"
      t.string :model, null: false
      t.string :prompt_version, null: false
      t.string :prompt_sha256, null: false
      t.jsonb :stats, null: false, default: {}
      t.text :error_message
      t.datetime :finalized_at
      t.datetime :activated_at
      t.datetime :deactivated_at
      t.timestamps

      t.index :pipeline_run_id, unique: true # 1 run <-> 1 backbone
      t.index %i[book_id version], unique: true
      t.index %i[id graph_version_id], unique: true # cible des clés composites des tables filles
      t.index :book_id, unique: true, where: "activation_state = 'active'", name: "index_narrative_backbones_one_active_per_book"
      t.index :graph_version_id

      t.check_constraint "run_kind = 'narrative_build'", name: "narrative_backbones_run_kind"
      t.check_constraint "version >= 1", name: "narrative_backbones_version_positive"
      t.check_constraint "status IN ('building', 'consolidating', 'finalized', 'failed', 'discarded')",
                         name: "narrative_backbones_status_values"
      t.check_constraint "activation_state IN ('candidate', 'active', 'archived')",
                         name: "narrative_backbones_activation_values"
      t.check_constraint "status = 'finalized' OR activation_state = 'candidate'",
                         name: "narrative_backbones_only_finalized_can_be_activated"
      t.check_constraint "activation_state <> 'active' OR activated_at IS NOT NULL",
                         name: "narrative_backbones_active_has_date"
      t.check_constraint "activation_state <> 'archived' OR (activated_at IS NOT NULL AND deactivated_at IS NOT NULL)",
                         name: "narrative_backbones_archived_has_dates"
      t.check_constraint "status <> 'finalized' OR finalized_at IS NOT NULL", name: "narrative_backbones_finalized_at"
      t.check_constraint "status NOT IN ('failed', 'discarded') OR error_message IS NOT NULL",
                         name: "narrative_backbones_failure_has_error"
      t.check_constraint "prompt_sha256 ~ '^[0-9a-f]{64}$'", name: "narrative_backbones_prompt_sha256_format"
    end

    # Même livre et même corpus que le graphe ; run 'narrative_build' du même corpus.
    add_foreign_key :narrative_backbones, :graph_versions,
                    column: %i[book_id graph_version_id corpus_version_id],
                    primary_key: %i[book_id id corpus_version_id], name: "fk_narrative_backbones_graph_version"
    add_foreign_key :narrative_backbones, :pipeline_runs,
                    column: %i[corpus_version_id pipeline_run_id run_kind],
                    primary_key: %i[corpus_version_id id kind], name: "fk_narrative_backbones_pipeline_run"

    create_table :character_profiles do |t|
      t.bigint :narrative_backbone_id, null: false
      t.bigint :graph_version_id, null: false
      t.bigint :entity_id, null: false
      t.string :role_label
      t.text :summary, null: false
      t.integer :spoiler_chapter
      t.jsonb :sources, null: false, default: {}
      t.string :model, null: false
      t.string :prompt_sha256, null: false
      t.bigint :llm_call_id
      t.timestamps

      t.index %i[narrative_backbone_id entity_id], unique: true
      t.index %i[graph_version_id entity_id]
      t.index :llm_call_id

      t.check_constraint "char_length(btrim(summary)) BETWEEN 40 AND 700", name: "character_profiles_summary_length"
      t.check_constraint "role_label IS NULL OR char_length(role_label) <= 120", name: "character_profiles_role_length"
      t.check_constraint "spoiler_chapter IS NULL OR spoiler_chapter >= 0", name: "character_profiles_spoiler_chapter"
      t.check_constraint "prompt_sha256 ~ '^[0-9a-f]{64}$'", name: "character_profiles_prompt_sha256_format"
    end

    # Le graphe de la fiche est celui de son backbone ; l'entité appartient à ce graphe.
    add_foreign_key :character_profiles, :narrative_backbones,
                    column: %i[narrative_backbone_id graph_version_id], primary_key: %i[id graph_version_id],
                    name: "fk_character_profiles_backbone"
    add_foreign_key :character_profiles, :entities,
                    column: %i[graph_version_id entity_id], primary_key: %i[graph_version_id id],
                    name: "fk_character_profiles_entity"
    add_foreign_key :character_profiles, :llm_calls, name: "fk_character_profiles_llm_call"

    execute guards_sql
    { "narrative_backbones" => "roman_guard_narrative_backbone",
      "character_profiles" => "roman_guard_narrative_child" }.each do |table, function|
      execute <<~SQL
        CREATE TRIGGER #{table}_guard BEFORE INSERT OR UPDATE OR DELETE ON #{table}
          FOR EACH ROW EXECUTE FUNCTION #{function}();
        CREATE TRIGGER #{table}_no_truncate BEFORE TRUNCATE ON #{table}
          FOR EACH STATEMENT EXECUTE FUNCTION roman_forbid_truncate();
        ALTER TABLE #{table} ENABLE ALWAYS TRIGGER #{table}_guard;
        ALTER TABLE #{table} ENABLE ALWAYS TRIGGER #{table}_no_truncate;
      SQL
    end
  end

  def down
    drop_table :character_profiles
    drop_table :narrative_backbones
    execute "DROP FUNCTION IF EXISTS roman_guard_narrative_child(); DROP FUNCTION IF EXISTS roman_guard_narrative_backbone();"
  end

  private

  # Mêmes règles que roman_guard_graph_version / roman_guard_graph_child, y compris l'exception de purge d'un
  # livre (AllowControlledBookPurge). Erreurs : ERRCODE 23000, message préfixé « roman: ».
  def guards_sql
    <<~SQL
      CREATE FUNCTION roman_guard_narrative_backbone() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        v_graph_status text;
        c_activation CONSTANT text[] := ARRAY['activation_state', 'activated_at', 'deactivated_at', 'updated_at'];
      BEGIN
        IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
        IF TG_OP = 'INSERT' THEN
          SELECT status INTO v_graph_status FROM graph_versions WHERE id = NEW.graph_version_id FOR SHARE;
          IF v_graph_status IS DISTINCT FROM 'finalized' THEN
            RAISE EXCEPTION USING ERRCODE = '23000',
              MESSAGE = 'roman: un backbone narratif ne peut être construit que sur un graphe finalisé';
          END IF;
          IF NEW.status <> 'building' OR NEW.activation_state <> 'candidate' THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: un backbone narratif naît au statut building, candidat';
          END IF;
          RETURN NEW;
        END IF;

        IF TG_OP = 'DELETE' THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: suppression du backbone narratif %s interdite', OLD.id);
        END IF;

        IF OLD.status = 'finalized' THEN
          IF (to_jsonb(NEW) - c_activation) IS DISTINCT FROM (to_jsonb(OLD) - c_activation) THEN
            RAISE EXCEPTION USING ERRCODE = '23000',
              MESSAGE = format('roman: backbone narratif %s finalisé : seules l''activation et la désactivation sont permises', OLD.id);
          END IF;
          IF NEW.activation_state IS DISTINCT FROM OLD.activation_state AND NOT (
               (OLD.activation_state = 'candidate' AND NEW.activation_state = 'active') OR
               (OLD.activation_state = 'active'    AND NEW.activation_state = 'archived') OR
               (OLD.activation_state = 'archived'  AND NEW.activation_state = 'active')
             ) THEN
            RAISE EXCEPTION USING ERRCODE = '23000',
              MESSAGE = format('roman: backbone narratif %s : activation %s -> %s interdite', OLD.id, OLD.activation_state, NEW.activation_state);
          END IF;
          RETURN NEW;
        END IF;

        IF OLD.status IN ('failed', 'discarded') THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: backbone narratif %s est %s (état final)', OLD.id, OLD.status);
        END IF;
        IF (NEW.id, NEW.book_id, NEW.corpus_version_id, NEW.graph_version_id, NEW.pipeline_run_id, NEW.run_kind,
            NEW.version, NEW.prompt_sha256)
           IS DISTINCT FROM (OLD.id, OLD.book_id, OLD.corpus_version_id, OLD.graph_version_id, OLD.pipeline_run_id,
            OLD.run_kind, OLD.version, OLD.prompt_sha256) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: identité d''un backbone narratif immuable';
        END IF;
        IF NEW.status IS DISTINCT FROM OLD.status AND NOT (
             (OLD.status = 'building'      AND NEW.status IN ('consolidating', 'failed', 'discarded')) OR
             (OLD.status = 'consolidating' AND NEW.status IN ('finalized', 'failed', 'discarded'))
           ) THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: backbone narratif %s : transition %s -> %s interdite', OLD.id, OLD.status, NEW.status);
        END IF;
        IF NEW.status = 'finalized' THEN
          NEW.finalized_at := COALESCE(NEW.finalized_at, now());
        END IF;
        RETURN NEW;
      END $$;

      CREATE FUNCTION roman_guard_narrative_child() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        v_nb bigint;
        v_status text;
      BEGIN
        IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
        IF TG_OP = 'UPDATE' AND NEW.narrative_backbone_id IS DISTINCT FROM OLD.narrative_backbone_id THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: %s.narrative_backbone_id est immuable (%s -> %s)', TG_TABLE_NAME, OLD.narrative_backbone_id, NEW.narrative_backbone_id);
        END IF;
        v_nb := CASE WHEN TG_OP = 'INSERT' THEN NEW.narrative_backbone_id ELSE OLD.narrative_backbone_id END;
        SELECT status INTO v_status FROM narrative_backbones WHERE id = v_nb FOR SHARE;
        IF NOT FOUND THEN
          RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
        END IF;
        IF v_status NOT IN ('building', 'consolidating') THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: backbone narratif %s est %s : %s interdit sur %s', v_nb, v_status, TG_OP, TG_TABLE_NAME);
        END IF;
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
      END $$;
    SQL
  end
end
