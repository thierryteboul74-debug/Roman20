# Gardes d'immutabilité PostgreSQL (K1, K2, K5, K7) — spécification ETAPE_4_2_3 §3, §4, §7, §9.
#
# Principe : des triggers BEFORE INSERT/UPDATE/DELETE (par ligne) et BEFORE TRUNCATE (par instruction)
# refusent toute écriture dans une version verrouillée. Ils s'appliquent à TOUTE écriture :
# ActiveRecord, insert_all, update_all, delete_all, SQL direct, cascades. Ils sont en ENABLE ALWAYS
# (actifs même avec session_replication_role = replica).
#  - Corpus : chapters / chunks modifiables seulement si la version est importing/chunking/embedding.
#  - Graphe : 6 tables modifiables seulement si la version est building/consolidating.
#    Le rattachement (corpus_version_id / graph_version_id) d'une ligne est immuable (K1).
#    Le parent est lu avec SELECT ... FOR SHARE (K2) : la finalisation (UPDATE de la version)
#    attend la fin des écritures en cours ; une écriture postérieure voit 'finalized' et échoue.
#  - Statuts : transitions contrôlées (K5) ; runs, appels LLM et dépenses figés une fois terminés (K7).
# Erreurs : ERRCODE 23000 (integrity_constraint_violation), message préfixé « roman: ».
class CreateImmutabilityGuards < ActiveRecord::Migration[8.1]
  CORPUS_CHILDREN = %w[chapters chunks].freeze
  GRAPH_CHILDREN = %w[chunk_extractions entities entity_aliases entity_mentions relations relation_evidences].freeze
  ROW_GUARDS = {
    "corpus_versions" => "roman_guard_corpus_version",
    "chapters" => "roman_guard_corpus_child",
    "chunks" => "roman_guard_corpus_child",
    "graph_versions" => "roman_guard_graph_version",
    "chunk_extractions" => "roman_guard_graph_child",
    "entities" => "roman_guard_graph_child",
    "entity_aliases" => "roman_guard_graph_child",
    "entity_mentions" => "roman_guard_graph_child",
    "relations" => "roman_guard_graph_child",
    "relation_evidences" => "roman_guard_graph_child",
    "pipeline_runs" => "roman_guard_pipeline_run",
    "llm_calls" => "roman_guard_llm_call",
    "ai_budgets" => "roman_guard_ai_budget",
    "ai_spend_entries" => "roman_guard_spend_entry"
  }.freeze
  FUNCTIONS = %w[
    roman_forbid_truncate roman_guard_corpus_version roman_guard_corpus_child roman_assert_graph_finalizable
    roman_guard_graph_version roman_guard_graph_child roman_guard_pipeline_run roman_guard_llm_call
    roman_guard_ai_budget roman_guard_spend_entry
  ].freeze

  def up
    execute functions_sql
    ROW_GUARDS.each do |table, function|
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
    ROW_GUARDS.each_key do |table|
      execute "DROP TRIGGER IF EXISTS #{table}_guard ON #{table}; DROP TRIGGER IF EXISTS #{table}_no_truncate ON #{table};"
    end
    FUNCTIONS.each { |function| execute "DROP FUNCTION IF EXISTS #{function}() CASCADE" }
    execute "DROP FUNCTION IF EXISTS roman_assert_graph_finalizable(bigint)"
  end

  private

  def functions_sql
    <<~'SQL'
      -- ===================== Commun =====================
      CREATE OR REPLACE FUNCTION roman_forbid_truncate() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: TRUNCATE interdit sur %s', TG_TABLE_NAME);
      END $$;

      -- ===================== Niveau corpus =====================
      CREATE OR REPLACE FUNCTION roman_guard_corpus_version() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'INSERT' THEN
          IF NEW.status <> 'importing' THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: une version de corpus naît au statut importing';
          END IF;
          RETURN NEW;
        END IF;

        IF TG_OP = 'DELETE' THEN
          IF OLD.status NOT IN ('importing', 'failed') THEN
            RAISE EXCEPTION USING ERRCODE = '23000',
              MESSAGE = format('roman: corpus_version %s est %s : suppression interdite', OLD.id, OLD.status);
          END IF;
          RETURN OLD;
        END IF;

        IF OLD.status IN ('sealed', 'failed') THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: corpus_version %s est %s : modification interdite', OLD.id, OLD.status);
        END IF;
        IF (NEW.id, NEW.book_id, NEW.version, NEW.source_sha256, NEW.run_kind)
           IS DISTINCT FROM (OLD.id, OLD.book_id, OLD.version, OLD.source_sha256, OLD.run_kind) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: identité d''une corpus_version immuable';
        END IF;
        IF OLD.pipeline_run_id IS NOT NULL AND NEW.pipeline_run_id IS DISTINCT FROM OLD.pipeline_run_id THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: le run d''ingestion d''une corpus_version est immuable';
        END IF;
        IF NEW.status IS DISTINCT FROM OLD.status AND NOT (
             (OLD.status = 'importing' AND NEW.status IN ('chunking', 'failed')) OR
             (OLD.status = 'chunking'  AND NEW.status IN ('embedding', 'failed')) OR
             (OLD.status = 'embedding' AND NEW.status IN ('sealed', 'failed'))
           ) THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: corpus_version %s : transition %s -> %s interdite', OLD.id, OLD.status, NEW.status);
        END IF;
        IF NEW.status = 'sealed' THEN
          IF NOT EXISTS (SELECT 1 FROM chunks WHERE corpus_version_id = NEW.id AND level = 'micro') THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: corpus_version %s sans micro-chunk : scellement impossible', NEW.id);
          END IF;
          IF EXISTS (SELECT 1 FROM chunks WHERE corpus_version_id = NEW.id AND level = 'micro' AND embedding IS NULL) THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: corpus_version %s : micro-chunk sans embedding, scellement impossible', NEW.id);
          END IF;
          NEW.sealed_at := COALESCE(NEW.sealed_at, now());
        END IF;
        RETURN NEW;
      END $$;

      CREATE OR REPLACE FUNCTION roman_guard_corpus_child() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        v_cv bigint;
        v_status text;
      BEGIN
        IF TG_OP = 'UPDATE' AND NEW.corpus_version_id IS DISTINCT FROM OLD.corpus_version_id THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: %s.corpus_version_id est immuable', TG_TABLE_NAME);
        END IF;
        v_cv := CASE WHEN TG_OP = 'INSERT' THEN NEW.corpus_version_id ELSE OLD.corpus_version_id END;
        SELECT status INTO v_status FROM corpus_versions WHERE id = v_cv FOR SHARE;
        IF NOT FOUND THEN
          RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
        END IF;
        IF v_status NOT IN ('importing', 'chunking', 'embedding') THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: corpus_version %s est %s : %s interdit sur %s', v_cv, v_status, TG_OP, TG_TABLE_NAME);
        END IF;
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
      END $$;

      -- ===================== Niveau graphe =====================
      CREATE OR REPLACE FUNCTION roman_assert_graph_finalizable(p_graph_version_id bigint) RETURNS void
      LANGUAGE plpgsql AS $$
      DECLARE
        v_expected integer;
        v_done integer;
        v_open integer;
      BEGIN
        SELECT pr.chunks_expected INTO v_expected
          FROM graph_versions gv JOIN pipeline_runs pr ON pr.id = gv.pipeline_run_id
         WHERE gv.id = p_graph_version_id;
        IF v_expected IS NULL THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: finalisation impossible : chunks_expected non renseigné sur le run';
        END IF;
        SELECT count(*) FILTER (WHERE status IN ('succeeded', 'skipped')),
               count(*) FILTER (WHERE status NOT IN ('succeeded', 'skipped'))
          INTO v_done, v_open
          FROM chunk_extractions WHERE graph_version_id = p_graph_version_id;
        IF v_open > 0 OR v_done <> v_expected THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: finalisation impossible : couverture %s/%s micro-chunks, %s extraction(s) non terminée(s)',
                             v_done, v_expected, v_open);
        END IF;
        IF EXISTS (SELECT 1 FROM relations r WHERE r.graph_version_id = p_graph_version_id
                    AND NOT EXISTS (SELECT 1 FROM relation_evidences e WHERE e.relation_id = r.id)) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: finalisation impossible : relation sans preuve';
        END IF;
        IF EXISTS (SELECT 1 FROM entities en WHERE en.graph_version_id = p_graph_version_id
                    AND NOT EXISTS (SELECT 1 FROM entity_aliases a WHERE a.entity_id = en.id
                                       AND a.normalized_alias = en.normalized_name)) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: finalisation impossible : entité sans alias égal à son nom normalisé';
        END IF;
        IF EXISTS (SELECT 1 FROM entities en WHERE en.graph_version_id = p_graph_version_id
                    AND NOT EXISTS (SELECT 1 FROM entity_mentions m WHERE m.entity_id = en.id)) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: finalisation impossible : entité sans mention';
        END IF;
      END $$;

      CREATE OR REPLACE FUNCTION roman_guard_graph_version() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        v_corpus_status text;
        c_activation CONSTANT text[] := ARRAY['activation_state', 'activated_at', 'deactivated_at', 'updated_at'];
      BEGIN
        IF TG_OP = 'INSERT' THEN
          SELECT status INTO v_corpus_status FROM corpus_versions WHERE id = NEW.corpus_version_id FOR SHARE;
          IF v_corpus_status IS DISTINCT FROM 'sealed' THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: un graphe ne peut être construit que sur un corpus scellé';
          END IF;
          IF NEW.status <> 'building' OR NEW.activation_state <> 'candidate' THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: un graphe naît au statut building, candidat';
          END IF;
          RETURN NEW;
        END IF;

        IF TG_OP = 'DELETE' THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: suppression de graph_version %s interdite (P3)', OLD.id);
        END IF;

        IF OLD.status = 'finalized' THEN
          IF (to_jsonb(NEW) - c_activation) IS DISTINCT FROM (to_jsonb(OLD) - c_activation) THEN
            RAISE EXCEPTION USING ERRCODE = '23000',
              MESSAGE = format('roman: graph_version %s finalisée : seules l''activation et la désactivation sont permises', OLD.id);
          END IF;
          IF NEW.activation_state IS DISTINCT FROM OLD.activation_state AND NOT (
               (OLD.activation_state = 'candidate' AND NEW.activation_state = 'active') OR
               (OLD.activation_state = 'active'    AND NEW.activation_state = 'archived') OR
               (OLD.activation_state = 'archived'  AND NEW.activation_state = 'active')
             ) THEN
            RAISE EXCEPTION USING ERRCODE = '23000',
              MESSAGE = format('roman: graph_version %s : activation %s -> %s interdite', OLD.id, OLD.activation_state, NEW.activation_state);
          END IF;
          RETURN NEW;
        END IF;

        IF OLD.status IN ('failed', 'discarded') THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: graph_version %s est %s (état final)', OLD.id, OLD.status);
        END IF;
        IF (NEW.id, NEW.book_id, NEW.corpus_version_id, NEW.pipeline_run_id, NEW.run_kind, NEW.prompt_sha256)
           IS DISTINCT FROM (OLD.id, OLD.book_id, OLD.corpus_version_id, OLD.pipeline_run_id, OLD.run_kind, OLD.prompt_sha256) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: identité d''une graph_version immuable';
        END IF;
        IF NEW.status IS DISTINCT FROM OLD.status AND NOT (
             (OLD.status = 'building'      AND NEW.status IN ('consolidating', 'failed', 'discarded')) OR
             (OLD.status = 'consolidating' AND NEW.status IN ('finalized', 'failed', 'discarded'))
           ) THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: graph_version %s : transition %s -> %s interdite', OLD.id, OLD.status, NEW.status);
        END IF;
        IF NEW.status = 'finalized' THEN
          PERFORM roman_assert_graph_finalizable(NEW.id);
          NEW.finalized_at := COALESCE(NEW.finalized_at, now());
        END IF;
        RETURN NEW;
      END $$;

      CREATE OR REPLACE FUNCTION roman_guard_graph_child() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        v_gv bigint;
        v_status text;
      BEGIN
        IF TG_OP = 'UPDATE' AND NEW.graph_version_id IS DISTINCT FROM OLD.graph_version_id THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: %s.graph_version_id est immuable (%s -> %s)', TG_TABLE_NAME, OLD.graph_version_id, NEW.graph_version_id);
        END IF;
        v_gv := CASE WHEN TG_OP = 'INSERT' THEN NEW.graph_version_id ELSE OLD.graph_version_id END;
        SELECT status INTO v_status FROM graph_versions WHERE id = v_gv FOR SHARE;
        IF NOT FOUND THEN
          RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
        END IF;
        IF v_status NOT IN ('building', 'consolidating') THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: graph_version %s est %s : %s interdit sur %s', v_gv, v_status, TG_OP, TG_TABLE_NAME);
        END IF;
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
      END $$;

      -- ===================== Traçabilité =====================
      CREATE OR REPLACE FUNCTION roman_guard_pipeline_run() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'INSERT' THEN
          IF NEW.status <> 'running' THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: un run naît au statut running';
          END IF;
          RETURN NEW;
        END IF;
        IF TG_OP = 'DELETE' THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: suppression du pipeline_run %s interdite', OLD.id);
        END IF;
        IF OLD.status IN ('succeeded', 'failed', 'cancelled') THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: pipeline_run %s terminé (%s) : modification interdite', OLD.id, OLD.status);
        END IF;
        IF (NEW.id, NEW.book_id, NEW.corpus_version_id, NEW.kind, NEW.started_at, NEW.ai_config, NEW.prompt_sha256)
           IS DISTINCT FROM (OLD.id, OLD.book_id, OLD.corpus_version_id, OLD.kind, OLD.started_at, OLD.ai_config, OLD.prompt_sha256) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: identité et instantané de configuration d''un run immuables';
        END IF;
        IF NEW.status IS DISTINCT FROM OLD.status AND NOT (
             (OLD.status = 'running' AND NEW.status IN ('paused', 'succeeded', 'failed', 'cancelled')) OR
             (OLD.status = 'paused'  AND NEW.status IN ('running', 'cancelled'))
           ) THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: pipeline_run %s : transition %s -> %s interdite', OLD.id, OLD.status, NEW.status);
        END IF;
        RETURN NEW;
      END $$;

      CREATE OR REPLACE FUNCTION roman_guard_llm_call() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'INSERT' THEN
          IF NEW.status <> 'in_flight' THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: un llm_call naît au statut in_flight';
          END IF;
          RETURN NEW;
        END IF;
        IF TG_OP = 'DELETE' THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: suppression du llm_call %s interdite', OLD.id);
        END IF;
        IF OLD.status <> 'in_flight' OR NEW.status NOT IN ('succeeded', 'failed') THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: llm_call %s : transition %s -> %s interdite', OLD.id, OLD.status, NEW.status);
        END IF;
        IF (NEW.corpus_version_id, NEW.pipeline_run_id, NEW.purpose, NEW.provider, NEW.model, NEW.request, NEW.request_sha256)
           IS DISTINCT FROM (OLD.corpus_version_id, OLD.pipeline_run_id, OLD.purpose, OLD.provider, OLD.model, OLD.request, OLD.request_sha256) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: requête d''un llm_call immuable';
        END IF;
        RETURN NEW;
      END $$;

      -- ===================== Budget (K7) =====================
      CREATE OR REPLACE FUNCTION roman_guard_ai_budget() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'INSERT' THEN RETURN NEW; END IF;
        IF TG_OP = 'DELETE' THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: suppression du budget %s interdite', OLD.id);
        END IF;
        IF OLD.status = 'closed' THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: budget %s clôturé : modification interdite', OLD.id);
        END IF;
        IF NEW.code IS DISTINCT FROM OLD.code THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: code de budget immuable';
        END IF;
        RETURN NEW;
      END $$;

      CREATE OR REPLACE FUNCTION roman_guard_spend_entry() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        c_mutable CONSTANT text[] := ARRAY['status', 'actual_usd', 'input_tokens', 'output_tokens', 'cache_read_tokens',
                                           'cache_write_tokens', 'provider_request_id', 'error_code', 'settled_at', 'updated_at'];
      BEGIN
        IF TG_OP = 'DELETE' THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: suppression de la dépense %s interdite', OLD.id);
        END IF;
        IF TG_OP = 'INSERT' THEN
          IF NOT ((NEW.entry_kind = 'charge' AND NEW.status = 'reserved') OR
                  (NEW.entry_kind = 'adjustment' AND NEW.status = 'settled')) THEN
            RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = 'roman: état initial de dépense invalide';
          END IF;
          RETURN NEW;
        END IF;
        IF NOT ((OLD.status = 'reserved' AND NEW.status IN ('settled', 'released', 'unknown')) OR
                (OLD.status = 'unknown'  AND NEW.status = 'settled')) THEN
          RAISE EXCEPTION USING ERRCODE = '23000',
            MESSAGE = format('roman: dépense %s : transition %s -> %s interdite', OLD.id, OLD.status, NEW.status);
        END IF;
        IF (to_jsonb(NEW) - c_mutable) IS DISTINCT FROM (to_jsonb(OLD) - c_mutable) THEN
          RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: dépense %s : colonnes immuables modifiées', OLD.id);
        END IF;
        RETURN NEW;
      END $$;
    SQL
  end
end
