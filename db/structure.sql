SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: unaccent; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS unaccent WITH SCHEMA public;


--
-- Name: vector; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS vector WITH SCHEMA public;


--
-- Name: roman_assert_graph_finalizable(bigint); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_assert_graph_finalizable(p_graph_version_id bigint) RETURNS void
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: roman_book_purge_active(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_book_purge_active() RETURNS boolean
    LANGUAGE sql STABLE
    AS $$
  SELECT coalesce(current_setting('roman.allow_book_purge', true), '') = 'on'
$$;


--
-- Name: roman_forbid_truncate(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_forbid_truncate() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  RAISE EXCEPTION USING ERRCODE = '23000', MESSAGE = format('roman: TRUNCATE interdit sur %s', TG_TABLE_NAME);
END $$;


--
-- Name: roman_guard_ai_budget(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_ai_budget() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: roman_guard_answer_record(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_answer_record() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  IF TG_OP = 'UPDATE' AND
     (to_jsonb(NEW) - ARRAY['reuse_count', 'feedback_up', 'feedback_down', 'revoked_at', 'updated_at', 'origin_message_id'])
       IS DISTINCT FROM (to_jsonb(OLD) - ARRAY['reuse_count', 'feedback_up', 'feedback_down', 'revoked_at', 'updated_at', 'origin_message_id']) THEN
    RAISE EXCEPTION USING ERRCODE = '23000',
      MESSAGE = format('roman: answer_record %s figé (seuls compteurs, avis et retrait du partage sont modifiables)', OLD.id);
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.origin_message_id IS DISTINCT FROM OLD.origin_message_id
     AND NEW.origin_message_id IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE = '23000',
      MESSAGE = format('roman: answer_record %s : le message d''origine ne peut qu''être mis à vide', OLD.id);
  END IF;
  RETURN NEW;
END $$;


--
-- Name: roman_guard_corpus_child(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_corpus_child() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  v_cv bigint;
  v_status text;
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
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


--
-- Name: roman_guard_corpus_summary(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_corpus_summary() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  v_status text;
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
  IF TG_OP <> 'INSERT' THEN
    RAISE EXCEPTION USING ERRCODE = '23000',
      MESSAGE = format('roman: corpus_summaries est en insertion seule (%s interdit)', TG_OP);
  END IF;
  SELECT status INTO v_status FROM corpus_versions WHERE id = NEW.corpus_version_id FOR SHARE;
  IF v_status IS DISTINCT FROM 'sealed' THEN
    RAISE EXCEPTION USING ERRCODE = '23000',
      MESSAGE = format('roman: résumé refusé, corpus_version %s n''est pas scellée (%s)', NEW.corpus_version_id, v_status);
  END IF;
  RETURN NEW;
END $$;


--
-- Name: roman_guard_corpus_version(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_corpus_version() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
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


--
-- Name: roman_guard_exploration_event(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_exploration_event() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION USING ERRCODE = '23000',
      MESSAGE = 'roman: exploration_events est en insertion seule (UPDATE interdit)';
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;


--
-- Name: roman_guard_graph_child(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_graph_child() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  v_gv bigint;
  v_status text;
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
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


--
-- Name: roman_guard_graph_version(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_graph_version() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  v_corpus_status text;
  c_activation CONSTANT text[] := ARRAY['activation_state', 'activated_at', 'deactivated_at', 'updated_at'];
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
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


--
-- Name: roman_guard_llm_call(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_llm_call() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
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


--
-- Name: roman_guard_narrative_backbone(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_narrative_backbone() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: roman_guard_narrative_child(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_narrative_child() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: roman_guard_pipeline_run(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_pipeline_run() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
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


--
-- Name: roman_guard_spend_entry(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.roman_guard_spend_entry() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  c_mutable CONSTANT text[] := ARRAY['status', 'actual_usd', 'input_tokens', 'output_tokens', 'cache_read_tokens',
                                     'cache_write_tokens', 'provider_request_id', 'error_code', 'settled_at', 'updated_at'];
BEGIN
  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; -- purge admin d'un livre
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


--
-- Name: french_unaccent; Type: TEXT SEARCH CONFIGURATION; Schema: public; Owner: -
--

CREATE TEXT SEARCH CONFIGURATION public.french_unaccent (
    PARSER = pg_catalog."default" );

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR asciiword WITH french_stem;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR word WITH public.unaccent, french_stem;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR numword WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR email WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR url WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR host WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR sfloat WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR version WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR hword_numpart WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR hword_part WITH public.unaccent, french_stem;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR hword_asciipart WITH french_stem;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR numhword WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR asciihword WITH french_stem;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR hword WITH public.unaccent, french_stem;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR url_path WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR file WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR "float" WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR "int" WITH simple;

ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
    ADD MAPPING FOR uint WITH simple;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: active_storage_attachments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_attachments (
    id bigint NOT NULL,
    name character varying NOT NULL,
    record_type character varying NOT NULL,
    record_id bigint NOT NULL,
    blob_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: active_storage_attachments_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_attachments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_attachments_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_attachments_id_seq OWNED BY public.active_storage_attachments.id;


--
-- Name: active_storage_blobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_blobs (
    id bigint NOT NULL,
    key character varying NOT NULL,
    filename character varying NOT NULL,
    content_type character varying,
    metadata text,
    service_name character varying NOT NULL,
    byte_size bigint NOT NULL,
    checksum character varying,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: active_storage_blobs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_blobs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_blobs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_blobs_id_seq OWNED BY public.active_storage_blobs.id;


--
-- Name: active_storage_variant_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.active_storage_variant_records (
    id bigint NOT NULL,
    blob_id bigint NOT NULL,
    variation_digest character varying NOT NULL
);


--
-- Name: active_storage_variant_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.active_storage_variant_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: active_storage_variant_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.active_storage_variant_records_id_seq OWNED BY public.active_storage_variant_records.id;


--
-- Name: ai_budgets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_budgets (
    id bigint NOT NULL,
    code character varying NOT NULL,
    cap_usd numeric(10,4) NOT NULL,
    reserved_usd numeric(12,6) DEFAULT 0.0 NOT NULL,
    spent_usd numeric(12,6) DEFAULT 0.0 NOT NULL,
    safety_margin numeric(4,3) DEFAULT 0.03 NOT NULL,
    status character varying DEFAULT 'open'::character varying NOT NULL,
    notes text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT ai_budgets_amounts CHECK (((cap_usd >= (0)::numeric) AND (reserved_usd >= (0)::numeric) AND (spent_usd >= (0)::numeric))),
    CONSTRAINT ai_budgets_margin CHECK (((safety_margin >= (0)::numeric) AND (safety_margin < (1)::numeric))),
    CONSTRAINT ai_budgets_status_values CHECK (((status)::text = ANY (ARRAY[('open'::character varying)::text, ('exhausted'::character varying)::text, ('closed'::character varying)::text])))
);


--
-- Name: ai_budgets_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.ai_budgets_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ai_budgets_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.ai_budgets_id_seq OWNED BY public.ai_budgets.id;


--
-- Name: ai_spend_entries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_spend_entries (
    id bigint NOT NULL,
    ai_budget_id bigint NOT NULL,
    idempotency_key character varying NOT NULL,
    entry_kind character varying DEFAULT 'charge'::character varying NOT NULL,
    adjusts_entry_id bigint,
    scope character varying NOT NULL,
    purpose character varying NOT NULL,
    provider character varying NOT NULL,
    model character varying NOT NULL,
    use_batch boolean DEFAULT false NOT NULL,
    status character varying DEFAULT 'reserved'::character varying NOT NULL,
    reserved_usd numeric(12,6) NOT NULL,
    actual_usd numeric(12,6),
    price_input_per_mtok numeric(10,4) NOT NULL,
    price_output_per_mtok numeric(10,4) NOT NULL,
    price_cache_read_per_mtok numeric(10,4),
    batch_multiplier numeric(4,3) DEFAULT 1.0 NOT NULL,
    pricing_version character varying NOT NULL,
    pricing_source character varying NOT NULL,
    est_input_tokens integer NOT NULL,
    est_output_tokens integer NOT NULL,
    input_tokens integer,
    output_tokens integer,
    cache_read_tokens integer,
    cache_write_tokens integer,
    provider_request_id character varying,
    error_code character varying,
    pipeline_run_id bigint,
    llm_call_id bigint,
    chat_id bigint,
    message_id bigint,
    adjustment_reason text,
    reserved_at timestamp(6) without time zone NOT NULL,
    settled_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT ase_adjustment_shape CHECK ((((entry_kind)::text <> 'adjustment'::text) OR ((adjusts_entry_id IS NOT NULL) AND (adjustment_reason IS NOT NULL) AND ((status)::text = 'settled'::text) AND (reserved_usd = (0)::numeric)))),
    CONSTRAINT ase_charge_amounts CHECK ((((entry_kind)::text <> 'charge'::text) OR ((reserved_usd >= (0)::numeric) AND ((actual_usd IS NULL) OR (actual_usd >= (0)::numeric))))),
    CONSTRAINT ase_kind_values CHECK (((entry_kind)::text = ANY (ARRAY[('charge'::character varying)::text, ('adjustment'::character varying)::text]))),
    CONSTRAINT ase_purpose_values CHECK (((purpose)::text = ANY ((ARRAY['embedding'::character varying, 'kg_extraction'::character varying, 'kg_consolidation'::character varying, 'evaluation_judge'::character varying, 'summary'::character varying, 'character_profile'::character varying, 'narrative_extraction'::character varying, 'narrative_verification'::character varying, 'rerank'::character varying, 'chat_answer'::character varying, 'query_embedding'::character varying, 'cache_check'::character varying])::text[]))),
    CONSTRAINT ase_reserved_no_actual CHECK ((((status)::text <> 'reserved'::text) OR (actual_usd IS NULL))),
    CONSTRAINT ase_scope_purpose CHECK (((((scope)::text = 'pipeline'::text) AND ((purpose)::text = ANY ((ARRAY['embedding'::character varying, 'kg_extraction'::character varying, 'kg_consolidation'::character varying, 'evaluation_judge'::character varying, 'summary'::character varying, 'character_profile'::character varying, 'narrative_extraction'::character varying, 'narrative_verification'::character varying])::text[])) AND (pipeline_run_id IS NOT NULL)) OR (((scope)::text = 'conversation'::text) AND ((purpose)::text = ANY ((ARRAY['rerank'::character varying, 'chat_answer'::character varying, 'query_embedding'::character varying, 'cache_check'::character varying])::text[])) AND (chat_id IS NOT NULL)))),
    CONSTRAINT ase_scope_values CHECK (((scope)::text = ANY (ARRAY[('pipeline'::character varying)::text, ('conversation'::character varying)::text]))),
    CONSTRAINT ase_settled_has_actual CHECK ((((status)::text <> 'settled'::text) OR ((actual_usd IS NOT NULL) AND (settled_at IS NOT NULL)))),
    CONSTRAINT ase_status_values CHECK (((status)::text = ANY (ARRAY[('reserved'::character varying)::text, ('settled'::character varying)::text, ('released'::character varying)::text, ('unknown'::character varying)::text]))),
    CONSTRAINT ase_tokens_positive CHECK (((est_input_tokens >= 0) AND (est_output_tokens >= 0) AND (COALESCE(input_tokens, 0) >= 0) AND (COALESCE(output_tokens, 0) >= 0)))
);


--
-- Name: ai_spend_entries_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.ai_spend_entries_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ai_spend_entries_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.ai_spend_entries_id_seq OWNED BY public.ai_spend_entries.id;


--
-- Name: answer_record_uses; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.answer_record_uses (
    id bigint NOT NULL,
    answer_record_id bigint NOT NULL,
    chat_id bigint NOT NULL,
    message_id bigint NOT NULL,
    kind character varying NOT NULL,
    match_level character varying,
    similarity double precision,
    verified_by_llm boolean DEFAULT false NOT NULL,
    feedback integer,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT answer_record_uses_feedback_values CHECK (((feedback IS NULL) OR (feedback = ANY (ARRAY['-1'::integer, 1])))),
    CONSTRAINT answer_record_uses_kind_values CHECK (((kind)::text = ANY (ARRAY[('computed'::character varying)::text, ('reused'::character varying)::text]))),
    CONSTRAINT answer_record_uses_level_iff_reused CHECK ((((kind)::text = 'reused'::text) = (match_level IS NOT NULL))),
    CONSTRAINT answer_record_uses_level_values CHECK (((match_level IS NULL) OR ((match_level)::text = ANY (ARRAY[('exact'::character varying)::text, ('similar'::character varying)::text]))))
);


--
-- Name: answer_record_uses_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.answer_record_uses_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: answer_record_uses_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.answer_record_uses_id_seq OWNED BY public.answer_record_uses.id;


--
-- Name: answer_records; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.answer_records (
    id bigint NOT NULL,
    book_id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    question text NOT NULL,
    question_normalized text NOT NULL,
    question_sha256 character varying NOT NULL,
    question_embedding public.vector(1536),
    intent character varying,
    scope character varying,
    keywords character varying[] DEFAULT '{}'::character varying[] NOT NULL,
    reading_limit_chapter integer,
    answer_prompt_sha256 character varying NOT NULL,
    model character varying NOT NULL,
    profile character varying,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    sources jsonb DEFAULT '[]'::jsonb NOT NULL,
    answer text NOT NULL,
    input_tokens integer,
    output_tokens integer,
    duration_ms integer,
    cost_usd numeric(12,6) DEFAULT 0.0 NOT NULL,
    shareable boolean DEFAULT false NOT NULL,
    origin_message_id bigint,
    reuse_count integer DEFAULT 0 NOT NULL,
    feedback_up integer DEFAULT 0 NOT NULL,
    feedback_down integer DEFAULT 0 NOT NULL,
    revoked_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT answer_records_answer_present CHECK ((length(answer) > 0)),
    CONSTRAINT answer_records_counters_positive CHECK (((reuse_count >= 0) AND (feedback_up >= 0) AND (feedback_down >= 0))),
    CONSTRAINT answer_records_prompt_sha256_format CHECK (((answer_prompt_sha256)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT answer_records_question_sha256_format CHECK (((question_sha256)::text ~ '^[0-9a-f]{64}$'::text))
);


--
-- Name: answer_records_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.answer_records_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: answer_records_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.answer_records_id_seq OWNED BY public.answer_records.id;


--
-- Name: ar_internal_metadata; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ar_internal_metadata (
    key character varying NOT NULL,
    value character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: artefacts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.artefacts (
    id bigint NOT NULL,
    chat_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: artefacts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.artefacts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: artefacts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.artefacts_id_seq OWNED BY public.artefacts.id;


--
-- Name: authors; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.authors (
    id bigint NOT NULL,
    first_name character varying,
    last_name character varying,
    bio text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: authors_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.authors_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: authors_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.authors_id_seq OWNED BY public.authors.id;


--
-- Name: book_genres; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.book_genres (
    id bigint NOT NULL,
    genre_id bigint NOT NULL,
    book_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: book_genres_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.book_genres_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: book_genres_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.book_genres_id_seq OWNED BY public.book_genres.id;


--
-- Name: books; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.books (
    id bigint NOT NULL,
    title character varying,
    awards text,
    description text,
    publication_year integer,
    page_number integer,
    author_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    image character varying,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL
);


--
-- Name: books_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.books_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: books_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.books_id_seq OWNED BY public.books.id;


--
-- Name: chapters; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chapters (
    id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    "position" integer NOT NULL,
    title character varying,
    start_char integer NOT NULL,
    end_char integer NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    kind character varying DEFAULT 'chapter'::character varying NOT NULL,
    parent_id bigint,
    CONSTRAINT chapters_kind_values CHECK (((kind)::text = ANY ((ARRAY['chapter'::character varying, 'part'::character varying])::text[]))),
    CONSTRAINT chapters_offsets CHECK (((start_char >= 0) AND (end_char > start_char))),
    CONSTRAINT chapters_position_positive CHECK (("position" >= 0))
);


--
-- Name: chapters_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.chapters_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: chapters_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.chapters_id_seq OWNED BY public.chapters.id;


--
-- Name: character_profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.character_profiles (
    id bigint NOT NULL,
    narrative_backbone_id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    entity_id bigint NOT NULL,
    role_label character varying,
    summary text NOT NULL,
    spoiler_chapter integer,
    sources jsonb DEFAULT '{}'::jsonb NOT NULL,
    model character varying NOT NULL,
    prompt_sha256 character varying NOT NULL,
    llm_call_id bigint,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT character_profiles_prompt_sha256_format CHECK (((prompt_sha256)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT character_profiles_role_length CHECK (((role_label IS NULL) OR (char_length((role_label)::text) <= 120))),
    CONSTRAINT character_profiles_spoiler_chapter CHECK (((spoiler_chapter IS NULL) OR (spoiler_chapter >= 0))),
    CONSTRAINT character_profiles_summary_length CHECK (((char_length(btrim(summary)) >= 40) AND (char_length(btrim(summary)) <= 700)))
);


--
-- Name: character_profiles_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.character_profiles_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: character_profiles_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.character_profiles_id_seq OWNED BY public.character_profiles.id;


--
-- Name: chats; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chats (
    id bigint NOT NULL,
    title character varying,
    book_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    user_id bigint NOT NULL,
    theme character varying,
    suggestions_enabled boolean DEFAULT true NOT NULL,
    mode character varying DEFAULT 'discussion'::character varying NOT NULL,
    alteration_type character varying,
    setup jsonb DEFAULT '{}'::jsonb NOT NULL
);


--
-- Name: chats_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.chats_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: chats_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.chats_id_seq OWNED BY public.chats.id;


--
-- Name: chunk_extractions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chunk_extractions (
    id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    pipeline_run_id bigint NOT NULL,
    chunk_id bigint NOT NULL,
    chunk_level character varying DEFAULT 'micro'::character varying NOT NULL,
    llm_call_id bigint,
    status character varying DEFAULT 'pending'::character varying NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    result jsonb,
    error_message text,
    processed_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT chunk_extractions_attempts CHECK ((attempts >= 0)),
    CONSTRAINT chunk_extractions_failed_has_error CHECK ((((status)::text <> 'failed'::text) OR (error_message IS NOT NULL))),
    CONSTRAINT chunk_extractions_micro_only CHECK (((chunk_level)::text = 'micro'::text)),
    CONSTRAINT chunk_extractions_status_values CHECK (((status)::text = ANY (ARRAY[('pending'::character varying)::text, ('processing'::character varying)::text, ('succeeded'::character varying)::text, ('skipped'::character varying)::text, ('failed'::character varying)::text]))),
    CONSTRAINT chunk_extractions_succeeded_has_result CHECK ((((status)::text <> 'succeeded'::text) OR (result IS NOT NULL)))
);


--
-- Name: chunk_extractions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.chunk_extractions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: chunk_extractions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.chunk_extractions_id_seq OWNED BY public.chunk_extractions.id;


--
-- Name: chunks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.chunks (
    id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    chapter_id bigint,
    level character varying NOT NULL,
    parent_id bigint,
    parent_level character varying,
    "position" integer NOT NULL,
    content text NOT NULL,
    start_char integer NOT NULL,
    end_char integer NOT NULL,
    page_start integer,
    page_end integer,
    token_count integer,
    embedding public.vector(1536),
    embedded_at timestamp(6) without time zone,
    search_vector tsvector GENERATED ALWAYS AS (to_tsvector('public.french_unaccent'::regconfig, content)) STORED,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT chunks_content_present CHECK ((content <> ''::text)),
    CONSTRAINT chunks_embedding_micro_only CHECK (((embedding IS NULL) OR ((level)::text = 'micro'::text))),
    CONSTRAINT chunks_embedding_timestamp CHECK (((embedding IS NULL) = (embedded_at IS NULL))),
    CONSTRAINT chunks_hierarchy CHECK (((((level)::text = 'macro'::text) AND (parent_id IS NULL) AND (parent_level IS NULL)) OR (((level)::text = 'meso'::text) AND (parent_id IS NOT NULL) AND ((parent_level)::text = 'macro'::text)) OR (((level)::text = 'micro'::text) AND (parent_id IS NOT NULL) AND ((parent_level)::text = 'meso'::text)))),
    CONSTRAINT chunks_level_values CHECK (((level)::text = ANY (ARRAY[('macro'::character varying)::text, ('meso'::character varying)::text, ('micro'::character varying)::text]))),
    CONSTRAINT chunks_offsets CHECK (((start_char >= 0) AND ((end_char - start_char) = char_length(content)))),
    CONSTRAINT chunks_pages CHECK ((((page_start IS NULL) AND (page_end IS NULL)) OR ((page_start >= 1) AND (page_end >= page_start)))),
    CONSTRAINT chunks_position_positive CHECK (("position" >= 0)),
    CONSTRAINT chunks_token_count CHECK (((token_count IS NULL) OR (token_count >= 0)))
);


--
-- Name: chunks_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.chunks_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: chunks_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.chunks_id_seq OWNED BY public.chunks.id;


--
-- Name: corpus_summaries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.corpus_summaries (
    id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    pipeline_run_id bigint NOT NULL,
    run_kind character varying DEFAULT 'summarization'::character varying NOT NULL,
    level character varying NOT NULL,
    chapter_id bigint,
    "position" integer NOT NULL,
    content text NOT NULL,
    structured jsonb DEFAULT '{}'::jsonb NOT NULL,
    embedding public.vector(1536),
    model character varying NOT NULL,
    prompt_version character varying NOT NULL,
    prompt_sha256 character varying NOT NULL,
    llm_call_id bigint,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    chunk_id bigint,
    chunk_level character varying,
    CONSTRAINT corpus_summaries_content_present CHECK ((length(content) > 0)),
    CONSTRAINT corpus_summaries_level_values CHECK (((level)::text = ANY (ARRAY[('chapter'::character varying)::text, ('macro'::character varying)::text, ('book'::character varying)::text]))),
    CONSTRAINT corpus_summaries_prompt_sha256_format CHECK (((prompt_sha256)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT corpus_summaries_run_kind CHECK (((run_kind)::text = 'summarization'::text)),
    CONSTRAINT corpus_summaries_target_by_level CHECK (((((level)::text = 'chapter'::text) AND (chapter_id IS NOT NULL) AND (chunk_id IS NULL)) OR (((level)::text = 'macro'::text) AND (chunk_id IS NOT NULL) AND ((chunk_level)::text = 'macro'::text)) OR (((level)::text = 'book'::text) AND (chapter_id IS NULL) AND (chunk_id IS NULL))))
);


--
-- Name: corpus_summaries_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.corpus_summaries_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: corpus_summaries_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.corpus_summaries_id_seq OWNED BY public.corpus_summaries.id;


--
-- Name: corpus_versions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.corpus_versions (
    id bigint NOT NULL,
    book_id bigint NOT NULL,
    version integer NOT NULL,
    status character varying DEFAULT 'importing'::character varying NOT NULL,
    source_filename character varying NOT NULL,
    source_sha256 character varying NOT NULL,
    language character varying DEFAULT 'fr'::character varying NOT NULL,
    content text,
    extractor_version character varying,
    chunker_version character varying,
    embedding_provider character varying,
    embedding_model character varying,
    embedding_dimensions integer,
    error_message text,
    sealed_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    pipeline_run_id bigint,
    run_kind character varying DEFAULT 'ingestion'::character varying NOT NULL,
    cleaning_version character varying,
    CONSTRAINT corpus_versions_embedding_dimensions_positive CHECK (((embedding_dimensions IS NULL) OR (embedding_dimensions > 0))),
    CONSTRAINT corpus_versions_failed_has_error CHECK ((((status)::text <> 'failed'::text) OR (error_message IS NOT NULL))),
    CONSTRAINT corpus_versions_has_ingestion_run CHECK ((((status)::text = ANY (ARRAY[('importing'::character varying)::text, ('failed'::character varying)::text])) OR (pipeline_run_id IS NOT NULL))),
    CONSTRAINT corpus_versions_run_kind CHECK (((run_kind)::text = 'ingestion'::text)),
    CONSTRAINT corpus_versions_sealed_is_complete CHECK ((((status)::text <> 'sealed'::text) OR ((sealed_at IS NOT NULL) AND (content IS NOT NULL) AND (embedding_provider IS NOT NULL) AND (embedding_model IS NOT NULL) AND (embedding_dimensions IS NOT NULL)))),
    CONSTRAINT corpus_versions_sha256_format CHECK (((source_sha256)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT corpus_versions_status_values CHECK (((status)::text = ANY (ARRAY[('importing'::character varying)::text, ('chunking'::character varying)::text, ('embedding'::character varying)::text, ('sealed'::character varying)::text, ('failed'::character varying)::text]))),
    CONSTRAINT corpus_versions_version_positive CHECK ((version >= 1))
);


--
-- Name: corpus_versions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.corpus_versions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: corpus_versions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.corpus_versions_id_seq OWNED BY public.corpus_versions.id;


--
-- Name: deletion_requests; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.deletion_requests (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    book_id bigint,
    book_title character varying NOT NULL,
    book_author character varying,
    reason character varying NOT NULL,
    status character varying DEFAULT 'pending'::character varying NOT NULL,
    processed_by_id bigint,
    processed_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT deletion_requests_reason_values CHECK (((reason)::text = ANY ((ARRAY['non_exploitable'::character varying, 'personal_document'::character varying, 'other'::character varying])::text[]))),
    CONSTRAINT deletion_requests_status_values CHECK (((status)::text = ANY ((ARRAY['pending'::character varying, 'deleted'::character varying, 'refused'::character varying])::text[])))
);


--
-- Name: deletion_requests_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.deletion_requests_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: deletion_requests_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.deletion_requests_id_seq OWNED BY public.deletion_requests.id;


--
-- Name: entities; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.entities (
    id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    name character varying NOT NULL,
    normalized_name character varying NOT NULL,
    entity_type character varying NOT NULL,
    description text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT entities_name_present CHECK ((btrim((name)::text) <> ''::text)),
    CONSTRAINT entities_normalized_name_format CHECK (((normalized_name)::text ~ '^[a-z0-9]+( [a-z0-9]+)*$'::text)),
    CONSTRAINT entities_type_values CHECK (((entity_type)::text = ANY (ARRAY[('character'::character varying)::text, ('location'::character varying)::text, ('organization'::character varying)::text, ('object'::character varying)::text, ('other'::character varying)::text])))
);


--
-- Name: entities_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.entities_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: entities_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.entities_id_seq OWNED BY public.entities.id;


--
-- Name: entity_aliases; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.entity_aliases (
    id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    entity_id bigint NOT NULL,
    normalized_alias character varying NOT NULL,
    display_alias character varying,
    mention_count integer DEFAULT 0 NOT NULL,
    is_ambiguous boolean DEFAULT false NOT NULL,
    origin character varying DEFAULT 'extracted'::character varying NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT entity_aliases_mention_count CHECK ((mention_count >= 0)),
    CONSTRAINT entity_aliases_normalized_format CHECK (((normalized_alias)::text ~ '^[a-z0-9]+( [a-z0-9]+)*$'::text)),
    CONSTRAINT entity_aliases_origin_values CHECK (((origin)::text = ANY (ARRAY[('extracted'::character varying)::text, ('name'::character varying)::text])))
);


--
-- Name: entity_aliases_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.entity_aliases_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: entity_aliases_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.entity_aliases_id_seq OWNED BY public.entity_aliases.id;


--
-- Name: entity_mentions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.entity_mentions (
    id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    entity_id bigint NOT NULL,
    chunk_extraction_id bigint NOT NULL,
    chunk_id bigint NOT NULL,
    surface_text character varying NOT NULL,
    start_char integer NOT NULL,
    end_char integer NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT entity_mentions_offsets CHECK (((start_char >= 0) AND (end_char > start_char) AND ((end_char - start_char) = char_length((surface_text)::text))))
);


--
-- Name: entity_mentions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.entity_mentions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: entity_mentions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.entity_mentions_id_seq OWNED BY public.entity_mentions.id;


--
-- Name: exploration_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.exploration_events (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    book_id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    chat_id bigint,
    message_id bigint,
    kind character varying NOT NULL,
    entity_id bigint,
    relation_id bigint,
    chunk_id bigint,
    chapter_from integer,
    chapter_to integer,
    stable_key character varying,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT exploration_events_chapter_range CHECK (((chapter_from IS NULL) OR (chapter_to IS NULL) OR (chapter_from <= chapter_to))),
    CONSTRAINT exploration_events_kind_values CHECK (((kind)::text = ANY (ARRAY[('entity_opened'::character varying)::text, ('entity_expanded'::character varying)::text, ('relation_opened'::character varying)::text, ('passage_opened'::character varying)::text, ('chapters_viewed'::character varying)::text, ('question_asked'::character varying)::text])))
);


--
-- Name: exploration_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.exploration_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: exploration_events_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.exploration_events_id_seq OWNED BY public.exploration_events.id;


--
-- Name: genres; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.genres (
    id bigint NOT NULL,
    name character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: genres_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.genres_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: genres_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.genres_id_seq OWNED BY public.genres.id;


--
-- Name: graph_versions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.graph_versions (
    id bigint NOT NULL,
    book_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    pipeline_run_id bigint NOT NULL,
    run_kind character varying DEFAULT 'graph_build'::character varying NOT NULL,
    status character varying DEFAULT 'building'::character varying NOT NULL,
    activation_state character varying DEFAULT 'candidate'::character varying NOT NULL,
    activated_at timestamp(6) without time zone,
    deactivated_at timestamp(6) without time zone,
    extraction_model character varying NOT NULL,
    consolidation_model character varying,
    prompt_version character varying NOT NULL,
    prompt_sha256 character varying NOT NULL,
    error_message text,
    finalized_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT graph_versions_activation_values CHECK (((activation_state)::text = ANY (ARRAY[('candidate'::character varying)::text, ('active'::character varying)::text, ('archived'::character varying)::text]))),
    CONSTRAINT graph_versions_active_has_date CHECK ((((activation_state)::text <> 'active'::text) OR (activated_at IS NOT NULL))),
    CONSTRAINT graph_versions_archived_has_dates CHECK ((((activation_state)::text <> 'archived'::text) OR ((activated_at IS NOT NULL) AND (deactivated_at IS NOT NULL)))),
    CONSTRAINT graph_versions_failure_has_error CHECK ((((status)::text <> ALL (ARRAY[('failed'::character varying)::text, ('discarded'::character varying)::text])) OR (error_message IS NOT NULL))),
    CONSTRAINT graph_versions_finalized_at CHECK ((((status)::text <> 'finalized'::text) OR (finalized_at IS NOT NULL))),
    CONSTRAINT graph_versions_only_finalized_can_be_activated CHECK ((((status)::text = 'finalized'::text) OR ((activation_state)::text = 'candidate'::text))),
    CONSTRAINT graph_versions_prompt_sha256_format CHECK (((prompt_sha256)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT graph_versions_run_kind CHECK (((run_kind)::text = 'graph_build'::text)),
    CONSTRAINT graph_versions_status_values CHECK (((status)::text = ANY (ARRAY[('building'::character varying)::text, ('consolidating'::character varying)::text, ('finalized'::character varying)::text, ('failed'::character varying)::text, ('discarded'::character varying)::text])))
);


--
-- Name: graph_versions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.graph_versions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: graph_versions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.graph_versions_id_seq OWNED BY public.graph_versions.id;


--
-- Name: llm_calls; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.llm_calls (
    id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    pipeline_run_id bigint NOT NULL,
    purpose character varying NOT NULL,
    provider character varying NOT NULL,
    model character varying NOT NULL,
    status character varying DEFAULT 'in_flight'::character varying NOT NULL,
    request jsonb DEFAULT '{}'::jsonb NOT NULL,
    request_sha256 character varying NOT NULL,
    response text,
    response_sha256 character varying,
    finish_reason character varying,
    http_status integer,
    input_tokens integer,
    output_tokens integer,
    cache_read_tokens integer,
    duration_ms integer,
    cost_usd numeric(12,6),
    error_message text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT llm_calls_counters CHECK (((COALESCE(input_tokens, 0) >= 0) AND (COALESCE(output_tokens, 0) >= 0) AND (COALESCE(cache_read_tokens, 0) >= 0) AND (COALESCE(duration_ms, 0) >= 0) AND (COALESCE(cost_usd, (0)::numeric) >= (0)::numeric))),
    CONSTRAINT llm_calls_failed_has_error CHECK ((((status)::text <> 'failed'::text) OR (error_message IS NOT NULL))),
    CONSTRAINT llm_calls_keeps_raw_output CHECK ((((purpose)::text = 'embedding'::text) OR ((status)::text <> 'succeeded'::text) OR (response IS NOT NULL))),
    CONSTRAINT llm_calls_purpose_values CHECK (((purpose)::text = ANY ((ARRAY['embedding'::character varying, 'kg_extraction'::character varying, 'kg_consolidation'::character varying, 'summary'::character varying, 'character_profile'::character varying, 'narrative_extraction'::character varying, 'narrative_verification'::character varying])::text[]))),
    CONSTRAINT llm_calls_request_sha256_format CHECK (((request_sha256)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT llm_calls_response_sha256_format CHECK (((response_sha256 IS NULL) OR ((response_sha256)::text ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT llm_calls_status_values CHECK (((status)::text = ANY (ARRAY[('in_flight'::character varying)::text, ('succeeded'::character varying)::text, ('failed'::character varying)::text])))
);


--
-- Name: llm_calls_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.llm_calls_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: llm_calls_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.llm_calls_id_seq OWNED BY public.llm_calls.id;


--
-- Name: message_sources; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.message_sources (
    id bigint NOT NULL,
    book_id bigint NOT NULL,
    chat_id bigint NOT NULL,
    message_id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    source_type character varying NOT NULL,
    chunk_id bigint,
    relation_id bigint,
    corpus_summary_id bigint,
    rank integer NOT NULL,
    distance double precision,
    rrf_score double precision,
    rerank_score double precision,
    final_score double precision,
    channels jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT message_sources_distance_range CHECK (((distance IS NULL) OR ((distance >= (0)::double precision) AND (distance <= (2)::double precision)))),
    CONSTRAINT message_sources_one_target CHECK (((((source_type)::text = 'chunk'::text) AND (chunk_id IS NOT NULL) AND (relation_id IS NULL) AND (corpus_summary_id IS NULL)) OR (((source_type)::text = 'relation'::text) AND (relation_id IS NOT NULL) AND (chunk_id IS NULL) AND (corpus_summary_id IS NULL)) OR (((source_type)::text = 'summary'::text) AND (corpus_summary_id IS NOT NULL) AND (chunk_id IS NULL) AND (relation_id IS NULL)))),
    CONSTRAINT message_sources_rank_positive CHECK ((rank >= 1))
);


--
-- Name: message_sources_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.message_sources_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: message_sources_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.message_sources_id_seq OWNED BY public.message_sources.id;


--
-- Name: messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.messages (
    id bigint NOT NULL,
    content text,
    chat_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    role character varying,
    suggestions jsonb DEFAULT '[]'::jsonb NOT NULL,
    persona jsonb DEFAULT '{}'::jsonb NOT NULL
);


--
-- Name: messages_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.messages_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: messages_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.messages_id_seq OWNED BY public.messages.id;


--
-- Name: narrative_backbones; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.narrative_backbones (
    id bigint NOT NULL,
    book_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    pipeline_run_id bigint NOT NULL,
    run_kind character varying DEFAULT 'narrative_build'::character varying NOT NULL,
    version integer NOT NULL,
    status character varying DEFAULT 'building'::character varying NOT NULL,
    activation_state character varying DEFAULT 'candidate'::character varying NOT NULL,
    model character varying NOT NULL,
    prompt_version character varying NOT NULL,
    prompt_sha256 character varying NOT NULL,
    stats jsonb DEFAULT '{}'::jsonb NOT NULL,
    error_message text,
    finalized_at timestamp(6) without time zone,
    activated_at timestamp(6) without time zone,
    deactivated_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT narrative_backbones_activation_values CHECK (((activation_state)::text = ANY ((ARRAY['candidate'::character varying, 'active'::character varying, 'archived'::character varying])::text[]))),
    CONSTRAINT narrative_backbones_active_has_date CHECK ((((activation_state)::text <> 'active'::text) OR (activated_at IS NOT NULL))),
    CONSTRAINT narrative_backbones_archived_has_dates CHECK ((((activation_state)::text <> 'archived'::text) OR ((activated_at IS NOT NULL) AND (deactivated_at IS NOT NULL)))),
    CONSTRAINT narrative_backbones_failure_has_error CHECK ((((status)::text <> ALL ((ARRAY['failed'::character varying, 'discarded'::character varying])::text[])) OR (error_message IS NOT NULL))),
    CONSTRAINT narrative_backbones_finalized_at CHECK ((((status)::text <> 'finalized'::text) OR (finalized_at IS NOT NULL))),
    CONSTRAINT narrative_backbones_only_finalized_can_be_activated CHECK ((((status)::text = 'finalized'::text) OR ((activation_state)::text = 'candidate'::text))),
    CONSTRAINT narrative_backbones_prompt_sha256_format CHECK (((prompt_sha256)::text ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT narrative_backbones_run_kind CHECK (((run_kind)::text = 'narrative_build'::text)),
    CONSTRAINT narrative_backbones_status_values CHECK (((status)::text = ANY ((ARRAY['building'::character varying, 'consolidating'::character varying, 'finalized'::character varying, 'failed'::character varying, 'discarded'::character varying])::text[]))),
    CONSTRAINT narrative_backbones_version_positive CHECK ((version >= 1))
);


--
-- Name: narrative_backbones_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.narrative_backbones_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: narrative_backbones_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.narrative_backbones_id_seq OWNED BY public.narrative_backbones.id;


--
-- Name: narrative_branch_points; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.narrative_branch_points (
    id bigint NOT NULL,
    narrative_backbone_id bigint NOT NULL,
    narrative_event_id bigint NOT NULL,
    rank smallint NOT NULL,
    question character varying NOT NULL,
    interest text,
    llm_call_id bigint,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT narrative_branch_points_interest_length CHECK (((interest IS NULL) OR (char_length(interest) <= 500))),
    CONSTRAINT narrative_branch_points_question_format CHECK ((((question)::text ~ '^Et si .+\?$'::text) AND (char_length((question)::text) <= 160))),
    CONSTRAINT narrative_branch_points_rank_positive CHECK ((rank >= 1))
);


--
-- Name: narrative_branch_points_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.narrative_branch_points_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: narrative_branch_points_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.narrative_branch_points_id_seq OWNED BY public.narrative_branch_points.id;


--
-- Name: narrative_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.narrative_events (
    id bigint NOT NULL,
    narrative_backbone_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    stable_key character varying NOT NULL,
    title character varying NOT NULL,
    description text NOT NULL,
    event_type character varying NOT NULL,
    chapter_id bigint NOT NULL,
    episode_chunk_id bigint,
    episode_chunk_level character varying DEFAULT 'macro'::character varying NOT NULL,
    narrative_order integer NOT NULL,
    story_order integer NOT NULL,
    story_time_label character varying,
    importance smallint NOT NULL,
    confidence smallint NOT NULL,
    validation_status character varying DEFAULT 'proposed'::character varying NOT NULL,
    sources jsonb DEFAULT '{}'::jsonb NOT NULL,
    branching_score numeric(6,2),
    branching_factors jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT narrative_events_confidence_range CHECK (((confidence >= 0) AND (confidence <= 100))),
    CONSTRAINT narrative_events_description_length CHECK (((char_length(btrim(description)) >= 3) AND (char_length(btrim(description)) <= 1500))),
    CONSTRAINT narrative_events_episode_is_macro CHECK (((episode_chunk_level)::text = 'macro'::text)),
    CONSTRAINT narrative_events_importance_range CHECK (((importance >= 1) AND (importance <= 5))),
    CONSTRAINT narrative_events_orders_positive CHECK (((narrative_order >= 1) AND (story_order >= 1))),
    CONSTRAINT narrative_events_stable_key_format CHECK ((((stable_key)::text ~ '^[a-z0-9]+(-[a-z0-9]+)*$'::text) AND (char_length((stable_key)::text) <= 80))),
    CONSTRAINT narrative_events_status_values CHECK (((validation_status)::text = ANY ((ARRAY['proposed'::character varying, 'verified'::character varying, 'rejected'::character varying, 'human_validated'::character varying])::text[]))),
    CONSTRAINT narrative_events_time_label_length CHECK (((story_time_label IS NULL) OR (char_length((story_time_label)::text) <= 120))),
    CONSTRAINT narrative_events_title_length CHECK (((char_length(btrim((title)::text)) >= 3) AND (char_length(btrim((title)::text)) <= 200))),
    CONSTRAINT narrative_events_type_values CHECK (((event_type)::text = ANY ((ARRAY['decision'::character varying, 'encounter'::character varying, 'revelation'::character varying, 'conflict'::character varying, 'journey'::character varying, 'obstacle'::character varying, 'action'::character varying, 'state'::character varying, 'resolution'::character varying])::text[])))
);


--
-- Name: narrative_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.narrative_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: narrative_events_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.narrative_events_id_seq OWNED BY public.narrative_events.id;


--
-- Name: narrative_evidences; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.narrative_evidences (
    id bigint NOT NULL,
    narrative_backbone_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    narrative_event_id bigint NOT NULL,
    chunk_id bigint NOT NULL,
    chunk_level character varying DEFAULT 'micro'::character varying NOT NULL,
    quote text NOT NULL,
    start_char integer NOT NULL,
    end_char integer NOT NULL,
    verdict character varying NOT NULL,
    llm_call_id bigint,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT narrative_evidences_chunk_is_micro CHECK (((chunk_level)::text = 'micro'::text)),
    CONSTRAINT narrative_evidences_offsets CHECK (((start_char >= 0) AND (end_char > start_char) AND ((end_char - start_char) = char_length(quote)))),
    CONSTRAINT narrative_evidences_verdict_values CHECK (((verdict)::text = ANY ((ARRAY['supported'::character varying, 'contradicted'::character varying])::text[])))
);


--
-- Name: narrative_evidences_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.narrative_evidences_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: narrative_evidences_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.narrative_evidences_id_seq OWNED BY public.narrative_evidences.id;


--
-- Name: narrative_participants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.narrative_participants (
    id bigint NOT NULL,
    narrative_backbone_id bigint NOT NULL,
    narrative_event_id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    entity_id bigint NOT NULL,
    role character varying NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT narrative_participants_role_values CHECK (((role)::text = ANY ((ARRAY['agent'::character varying, 'patient'::character varying, 'witness'::character varying, 'location'::character varying, 'object'::character varying])::text[])))
);


--
-- Name: narrative_participants_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.narrative_participants_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: narrative_participants_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.narrative_participants_id_seq OWNED BY public.narrative_participants.id;


--
-- Name: notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notifications (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    kind character varying NOT NULL,
    book_title character varying NOT NULL,
    book_author character varying,
    read_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT notifications_kind_values CHECK (((kind)::text = ANY ((ARRAY['book_deleted'::character varying, 'request_refused'::character varying])::text[])))
);


--
-- Name: notifications_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.notifications_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: notifications_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.notifications_id_seq OWNED BY public.notifications.id;


--
-- Name: pipeline_runs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pipeline_runs (
    id bigint NOT NULL,
    book_id bigint NOT NULL,
    corpus_version_id bigint NOT NULL,
    kind character varying NOT NULL,
    status character varying DEFAULT 'running'::character varying NOT NULL,
    ai_config jsonb DEFAULT '{}'::jsonb NOT NULL,
    generation_model character varying,
    embedding_model character varying,
    prompt_version character varying,
    prompt_sha256 character varying,
    chunks_expected integer,
    pause_reason character varying,
    paused_at timestamp(6) without time zone,
    error_message text,
    started_at timestamp(6) without time zone NOT NULL,
    finished_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT pipeline_runs_chronology CHECK (((finished_at IS NULL) OR (finished_at >= started_at))),
    CONSTRAINT pipeline_runs_chunks_expected CHECK (((chunks_expected IS NULL) OR (chunks_expected >= 0))),
    CONSTRAINT pipeline_runs_failure_has_error CHECK ((((status)::text <> ALL (ARRAY[('failed'::character varying)::text, ('cancelled'::character varying)::text])) OR (error_message IS NOT NULL))),
    CONSTRAINT pipeline_runs_finished_iff_closed CHECK ((((status)::text = ANY (ARRAY[('running'::character varying)::text, ('paused'::character varying)::text])) = (finished_at IS NULL))),
    CONSTRAINT pipeline_runs_graph_build_has_prompt CHECK ((((kind)::text <> 'graph_build'::text) OR ((generation_model IS NOT NULL) AND (prompt_version IS NOT NULL) AND (prompt_sha256 IS NOT NULL)))),
    CONSTRAINT pipeline_runs_kind_values CHECK (((kind)::text = ANY ((ARRAY['ingestion'::character varying, 'graph_build'::character varying, 'summarization'::character varying, 'narrative_build'::character varying])::text[]))),
    CONSTRAINT pipeline_runs_narrative_build_has_prompt CHECK ((((kind)::text <> 'narrative_build'::text) OR ((generation_model IS NOT NULL) AND (prompt_version IS NOT NULL) AND (prompt_sha256 IS NOT NULL)))),
    CONSTRAINT pipeline_runs_pause_reason CHECK ((((status)::text <> 'paused'::text) OR ((pause_reason)::text = ANY (ARRAY[('budget'::character varying)::text, ('manual'::character varying)::text, ('error'::character varying)::text])))),
    CONSTRAINT pipeline_runs_paused_at CHECK ((((status)::text = 'paused'::text) = (paused_at IS NOT NULL))),
    CONSTRAINT pipeline_runs_prompt_sha256_format CHECK (((prompt_sha256 IS NULL) OR ((prompt_sha256)::text ~ '^[0-9a-f]{64}$'::text))),
    CONSTRAINT pipeline_runs_status_values CHECK (((status)::text = ANY (ARRAY[('running'::character varying)::text, ('paused'::character varying)::text, ('succeeded'::character varying)::text, ('failed'::character varying)::text, ('cancelled'::character varying)::text])))
);


--
-- Name: pipeline_runs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.pipeline_runs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: pipeline_runs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.pipeline_runs_id_seq OWNED BY public.pipeline_runs.id;


--
-- Name: predicates; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.predicates (
    id bigint NOT NULL,
    code character varying NOT NULL,
    label character varying NOT NULL,
    description text,
    category character varying NOT NULL,
    is_symmetric boolean DEFAULT false NOT NULL,
    active boolean DEFAULT true NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT predicates_category_values CHECK (((category)::text = ANY (ARRAY[('spatial'::character varying)::text, ('social'::character varying)::text, ('action'::character varying)::text, ('possession'::character varying)::text, ('other'::character varying)::text]))),
    CONSTRAINT predicates_code_format CHECK (((code)::text ~ '^[a-z][a-z0-9_]*$'::text))
);


--
-- Name: predicates_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.predicates_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: predicates_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.predicates_id_seq OWNED BY public.predicates.id;


--
-- Name: relation_evidences; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.relation_evidences (
    id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    relation_id bigint NOT NULL,
    chunk_extraction_id bigint NOT NULL,
    chunk_id bigint NOT NULL,
    quote text NOT NULL,
    start_char integer NOT NULL,
    end_char integer NOT NULL,
    assertion_type character varying NOT NULL,
    quality_score smallint NOT NULL,
    extraction_confidence smallint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT relation_evidences_assertion_type_values CHECK (((assertion_type)::text = ANY (ARRAY[('explicit'::character varying)::text, ('inferred'::character varying)::text, ('interpreted'::character varying)::text]))),
    CONSTRAINT relation_evidences_offsets CHECK (((start_char >= 0) AND (end_char > start_char) AND ((end_char - start_char) = char_length(quote)))),
    CONSTRAINT relation_evidences_scores_range CHECK (((quality_score >= 0) AND (quality_score <= 100) AND ((extraction_confidence >= 0) AND (extraction_confidence <= 100))))
);


--
-- Name: relation_evidences_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.relation_evidences_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: relation_evidences_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.relation_evidences_id_seq OWNED BY public.relation_evidences.id;


--
-- Name: relations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.relations (
    id bigint NOT NULL,
    graph_version_id bigint NOT NULL,
    subject_entity_id bigint NOT NULL,
    predicate_id bigint NOT NULL,
    object_entity_id bigint NOT NULL,
    assertion_type character varying NOT NULL,
    score_evidence_nature smallint NOT NULL,
    score_evidence_quality smallint NOT NULL,
    score_corroboration smallint NOT NULL,
    score_extraction smallint NOT NULL,
    confidence_score numeric(5,2) GENERATED ALWAYS AS (((((0.40 * (score_evidence_nature)::numeric) + (0.25 * (score_evidence_quality)::numeric)) + (0.20 * (score_corroboration)::numeric)) + (0.15 * (score_extraction)::numeric))) STORED,
    scoring_version character varying DEFAULT 'v1'::character varying NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    CONSTRAINT relations_assertion_type_values CHECK (((assertion_type)::text = ANY (ARRAY[('explicit'::character varying)::text, ('inferred'::character varying)::text, ('interpreted'::character varying)::text]))),
    CONSTRAINT relations_distinct_entities CHECK ((subject_entity_id <> object_entity_id)),
    CONSTRAINT relations_score_components_range CHECK (((score_evidence_nature >= 0) AND (score_evidence_nature <= 100) AND ((score_evidence_quality >= 0) AND (score_evidence_quality <= 100)) AND ((score_corroboration >= 0) AND (score_corroboration <= 100)) AND ((score_extraction >= 0) AND (score_extraction <= 100))))
);


--
-- Name: relations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.relations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: relations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.relations_id_seq OWNED BY public.relations.id;


--
-- Name: schema_migrations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.schema_migrations (
    version character varying NOT NULL
);


--
-- Name: solid_cable_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_cable_messages (
    id bigint NOT NULL,
    channel bytea NOT NULL,
    payload bytea NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    channel_hash bigint NOT NULL
);


--
-- Name: solid_cable_messages_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_cable_messages_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_cable_messages_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_cable_messages_id_seq OWNED BY public.solid_cable_messages.id;


--
-- Name: solid_cache_entries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_cache_entries (
    id bigint NOT NULL,
    key bytea NOT NULL,
    value bytea NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    key_hash bigint NOT NULL,
    byte_size integer NOT NULL
);


--
-- Name: solid_cache_entries_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_cache_entries_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_cache_entries_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_cache_entries_id_seq OWNED BY public.solid_cache_entries.id;


--
-- Name: solid_queue_batch_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_batch_executions (
    id bigint NOT NULL,
    job_id bigint NOT NULL,
    batch_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_batch_executions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_batch_executions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_batch_executions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_batch_executions_id_seq OWNED BY public.solid_queue_batch_executions.id;


--
-- Name: solid_queue_batches; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_batches (
    id bigint NOT NULL,
    active_job_batch_id character varying,
    description character varying,
    on_finish text,
    on_success text,
    on_failure text,
    metadata text,
    total_jobs integer DEFAULT 0 NOT NULL,
    completed_jobs integer DEFAULT 0 NOT NULL,
    failed_jobs integer DEFAULT 0 NOT NULL,
    enqueued_at timestamp(6) without time zone,
    finished_at timestamp(6) without time zone,
    failed_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_batches_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_batches_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_batches_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_batches_id_seq OWNED BY public.solid_queue_batches.id;


--
-- Name: solid_queue_blocked_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_blocked_executions (
    id bigint NOT NULL,
    job_id bigint NOT NULL,
    queue_name character varying NOT NULL,
    priority integer DEFAULT 0 NOT NULL,
    concurrency_key character varying NOT NULL,
    expires_at timestamp(6) without time zone NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_blocked_executions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_blocked_executions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_blocked_executions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_blocked_executions_id_seq OWNED BY public.solid_queue_blocked_executions.id;


--
-- Name: solid_queue_claimed_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_claimed_executions (
    id bigint NOT NULL,
    job_id bigint NOT NULL,
    process_id bigint,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_claimed_executions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_claimed_executions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_claimed_executions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_claimed_executions_id_seq OWNED BY public.solid_queue_claimed_executions.id;


--
-- Name: solid_queue_failed_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_failed_executions (
    id bigint NOT NULL,
    job_id bigint NOT NULL,
    error text,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_failed_executions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_failed_executions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_failed_executions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_failed_executions_id_seq OWNED BY public.solid_queue_failed_executions.id;


--
-- Name: solid_queue_jobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_jobs (
    id bigint NOT NULL,
    queue_name character varying NOT NULL,
    class_name character varying NOT NULL,
    arguments text,
    priority integer DEFAULT 0 NOT NULL,
    active_job_id character varying,
    scheduled_at timestamp(6) without time zone,
    finished_at timestamp(6) without time zone,
    concurrency_key character varying,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    batch_id bigint
);


--
-- Name: solid_queue_jobs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_jobs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_jobs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_jobs_id_seq OWNED BY public.solid_queue_jobs.id;


--
-- Name: solid_queue_pauses; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_pauses (
    id bigint NOT NULL,
    queue_name character varying NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_pauses_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_pauses_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_pauses_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_pauses_id_seq OWNED BY public.solid_queue_pauses.id;


--
-- Name: solid_queue_processes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_processes (
    id bigint NOT NULL,
    kind character varying NOT NULL,
    last_heartbeat_at timestamp(6) without time zone NOT NULL,
    supervisor_id bigint,
    pid integer NOT NULL,
    hostname character varying,
    metadata text,
    created_at timestamp(6) without time zone NOT NULL,
    name character varying NOT NULL
);


--
-- Name: solid_queue_processes_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_processes_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_processes_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_processes_id_seq OWNED BY public.solid_queue_processes.id;


--
-- Name: solid_queue_ready_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_ready_executions (
    id bigint NOT NULL,
    job_id bigint NOT NULL,
    queue_name character varying NOT NULL,
    priority integer DEFAULT 0 NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_ready_executions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_ready_executions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_ready_executions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_ready_executions_id_seq OWNED BY public.solid_queue_ready_executions.id;


--
-- Name: solid_queue_recurring_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_recurring_executions (
    id bigint NOT NULL,
    job_id bigint NOT NULL,
    task_key character varying NOT NULL,
    run_at timestamp(6) without time zone NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_recurring_executions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_recurring_executions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_recurring_executions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_recurring_executions_id_seq OWNED BY public.solid_queue_recurring_executions.id;


--
-- Name: solid_queue_recurring_tasks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_recurring_tasks (
    id bigint NOT NULL,
    key character varying NOT NULL,
    schedule character varying NOT NULL,
    command character varying(2048),
    class_name character varying,
    arguments text,
    queue_name character varying,
    priority integer DEFAULT 0,
    static boolean DEFAULT true NOT NULL,
    description text,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_recurring_tasks_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_recurring_tasks_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_recurring_tasks_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_recurring_tasks_id_seq OWNED BY public.solid_queue_recurring_tasks.id;


--
-- Name: solid_queue_scheduled_executions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_scheduled_executions (
    id bigint NOT NULL,
    job_id bigint NOT NULL,
    queue_name character varying NOT NULL,
    priority integer DEFAULT 0 NOT NULL,
    scheduled_at timestamp(6) without time zone NOT NULL,
    created_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_scheduled_executions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_scheduled_executions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_scheduled_executions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_scheduled_executions_id_seq OWNED BY public.solid_queue_scheduled_executions.id;


--
-- Name: solid_queue_semaphores; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.solid_queue_semaphores (
    id bigint NOT NULL,
    key character varying NOT NULL,
    value integer DEFAULT 1 NOT NULL,
    expires_at timestamp(6) without time zone NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL
);


--
-- Name: solid_queue_semaphores_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.solid_queue_semaphores_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: solid_queue_semaphores_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.solid_queue_semaphores_id_seq OWNED BY public.solid_queue_semaphores.id;


--
-- Name: users; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.users (
    id bigint NOT NULL,
    email character varying DEFAULT ''::character varying NOT NULL,
    encrypted_password character varying DEFAULT ''::character varying NOT NULL,
    reset_password_token character varying,
    reset_password_sent_at timestamp(6) without time zone,
    remember_created_at timestamp(6) without time zone,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    first_name character varying,
    last_name character varying,
    language character varying,
    admin boolean DEFAULT false NOT NULL
);


--
-- Name: users_books; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.users_books (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    book_id bigint NOT NULL,
    created_at timestamp(6) without time zone NOT NULL,
    updated_at timestamp(6) without time zone NOT NULL,
    reading_limit_chapter integer,
    CONSTRAINT users_books_reading_limit_positive CHECK (((reading_limit_chapter IS NULL) OR (reading_limit_chapter >= 0)))
);


--
-- Name: users_books_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.users_books_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: users_books_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.users_books_id_seq OWNED BY public.users_books.id;


--
-- Name: users_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.users_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: users_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.users_id_seq OWNED BY public.users.id;


--
-- Name: active_storage_attachments id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments ALTER COLUMN id SET DEFAULT nextval('public.active_storage_attachments_id_seq'::regclass);


--
-- Name: active_storage_blobs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_blobs ALTER COLUMN id SET DEFAULT nextval('public.active_storage_blobs_id_seq'::regclass);


--
-- Name: active_storage_variant_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records ALTER COLUMN id SET DEFAULT nextval('public.active_storage_variant_records_id_seq'::regclass);


--
-- Name: ai_budgets id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_budgets ALTER COLUMN id SET DEFAULT nextval('public.ai_budgets_id_seq'::regclass);


--
-- Name: ai_spend_entries id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_spend_entries ALTER COLUMN id SET DEFAULT nextval('public.ai_spend_entries_id_seq'::regclass);


--
-- Name: answer_record_uses id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_record_uses ALTER COLUMN id SET DEFAULT nextval('public.answer_record_uses_id_seq'::regclass);


--
-- Name: answer_records id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_records ALTER COLUMN id SET DEFAULT nextval('public.answer_records_id_seq'::regclass);


--
-- Name: artefacts id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artefacts ALTER COLUMN id SET DEFAULT nextval('public.artefacts_id_seq'::regclass);


--
-- Name: authors id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.authors ALTER COLUMN id SET DEFAULT nextval('public.authors_id_seq'::regclass);


--
-- Name: book_genres id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.book_genres ALTER COLUMN id SET DEFAULT nextval('public.book_genres_id_seq'::regclass);


--
-- Name: books id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.books ALTER COLUMN id SET DEFAULT nextval('public.books_id_seq'::regclass);


--
-- Name: chapters id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chapters ALTER COLUMN id SET DEFAULT nextval('public.chapters_id_seq'::regclass);


--
-- Name: character_profiles id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.character_profiles ALTER COLUMN id SET DEFAULT nextval('public.character_profiles_id_seq'::regclass);


--
-- Name: chats id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chats ALTER COLUMN id SET DEFAULT nextval('public.chats_id_seq'::regclass);


--
-- Name: chunk_extractions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunk_extractions ALTER COLUMN id SET DEFAULT nextval('public.chunk_extractions_id_seq'::regclass);


--
-- Name: chunks id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunks ALTER COLUMN id SET DEFAULT nextval('public.chunks_id_seq'::regclass);


--
-- Name: corpus_summaries id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_summaries ALTER COLUMN id SET DEFAULT nextval('public.corpus_summaries_id_seq'::regclass);


--
-- Name: corpus_versions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_versions ALTER COLUMN id SET DEFAULT nextval('public.corpus_versions_id_seq'::regclass);


--
-- Name: deletion_requests id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.deletion_requests ALTER COLUMN id SET DEFAULT nextval('public.deletion_requests_id_seq'::regclass);


--
-- Name: entities id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entities ALTER COLUMN id SET DEFAULT nextval('public.entities_id_seq'::regclass);


--
-- Name: entity_aliases id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entity_aliases ALTER COLUMN id SET DEFAULT nextval('public.entity_aliases_id_seq'::regclass);


--
-- Name: entity_mentions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entity_mentions ALTER COLUMN id SET DEFAULT nextval('public.entity_mentions_id_seq'::regclass);


--
-- Name: exploration_events id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events ALTER COLUMN id SET DEFAULT nextval('public.exploration_events_id_seq'::regclass);


--
-- Name: genres id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.genres ALTER COLUMN id SET DEFAULT nextval('public.genres_id_seq'::regclass);


--
-- Name: graph_versions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.graph_versions ALTER COLUMN id SET DEFAULT nextval('public.graph_versions_id_seq'::regclass);


--
-- Name: llm_calls id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.llm_calls ALTER COLUMN id SET DEFAULT nextval('public.llm_calls_id_seq'::regclass);


--
-- Name: message_sources id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources ALTER COLUMN id SET DEFAULT nextval('public.message_sources_id_seq'::regclass);


--
-- Name: messages id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages ALTER COLUMN id SET DEFAULT nextval('public.messages_id_seq'::regclass);


--
-- Name: narrative_backbones id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_backbones ALTER COLUMN id SET DEFAULT nextval('public.narrative_backbones_id_seq'::regclass);


--
-- Name: narrative_branch_points id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_branch_points ALTER COLUMN id SET DEFAULT nextval('public.narrative_branch_points_id_seq'::regclass);


--
-- Name: narrative_events id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_events ALTER COLUMN id SET DEFAULT nextval('public.narrative_events_id_seq'::regclass);


--
-- Name: narrative_evidences id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_evidences ALTER COLUMN id SET DEFAULT nextval('public.narrative_evidences_id_seq'::regclass);


--
-- Name: narrative_participants id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_participants ALTER COLUMN id SET DEFAULT nextval('public.narrative_participants_id_seq'::regclass);


--
-- Name: notifications id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications ALTER COLUMN id SET DEFAULT nextval('public.notifications_id_seq'::regclass);


--
-- Name: pipeline_runs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pipeline_runs ALTER COLUMN id SET DEFAULT nextval('public.pipeline_runs_id_seq'::regclass);


--
-- Name: predicates id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.predicates ALTER COLUMN id SET DEFAULT nextval('public.predicates_id_seq'::regclass);


--
-- Name: relation_evidences id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relation_evidences ALTER COLUMN id SET DEFAULT nextval('public.relation_evidences_id_seq'::regclass);


--
-- Name: relations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relations ALTER COLUMN id SET DEFAULT nextval('public.relations_id_seq'::regclass);


--
-- Name: solid_cable_messages id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_cable_messages ALTER COLUMN id SET DEFAULT nextval('public.solid_cable_messages_id_seq'::regclass);


--
-- Name: solid_cache_entries id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_cache_entries ALTER COLUMN id SET DEFAULT nextval('public.solid_cache_entries_id_seq'::regclass);


--
-- Name: solid_queue_batch_executions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_batch_executions ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_batch_executions_id_seq'::regclass);


--
-- Name: solid_queue_batches id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_batches ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_batches_id_seq'::regclass);


--
-- Name: solid_queue_blocked_executions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_blocked_executions ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_blocked_executions_id_seq'::regclass);


--
-- Name: solid_queue_claimed_executions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_claimed_executions ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_claimed_executions_id_seq'::regclass);


--
-- Name: solid_queue_failed_executions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_failed_executions ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_failed_executions_id_seq'::regclass);


--
-- Name: solid_queue_jobs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_jobs ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_jobs_id_seq'::regclass);


--
-- Name: solid_queue_pauses id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_pauses ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_pauses_id_seq'::regclass);


--
-- Name: solid_queue_processes id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_processes ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_processes_id_seq'::regclass);


--
-- Name: solid_queue_ready_executions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_ready_executions ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_ready_executions_id_seq'::regclass);


--
-- Name: solid_queue_recurring_executions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_recurring_executions ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_recurring_executions_id_seq'::regclass);


--
-- Name: solid_queue_recurring_tasks id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_recurring_tasks ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_recurring_tasks_id_seq'::regclass);


--
-- Name: solid_queue_scheduled_executions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_scheduled_executions ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_scheduled_executions_id_seq'::regclass);


--
-- Name: solid_queue_semaphores id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_semaphores ALTER COLUMN id SET DEFAULT nextval('public.solid_queue_semaphores_id_seq'::regclass);


--
-- Name: users id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users ALTER COLUMN id SET DEFAULT nextval('public.users_id_seq'::regclass);


--
-- Name: users_books id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users_books ALTER COLUMN id SET DEFAULT nextval('public.users_books_id_seq'::regclass);


--
-- Name: active_storage_attachments active_storage_attachments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments
    ADD CONSTRAINT active_storage_attachments_pkey PRIMARY KEY (id);


--
-- Name: active_storage_blobs active_storage_blobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_blobs
    ADD CONSTRAINT active_storage_blobs_pkey PRIMARY KEY (id);


--
-- Name: active_storage_variant_records active_storage_variant_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records
    ADD CONSTRAINT active_storage_variant_records_pkey PRIMARY KEY (id);


--
-- Name: ai_budgets ai_budgets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_budgets
    ADD CONSTRAINT ai_budgets_pkey PRIMARY KEY (id);


--
-- Name: ai_spend_entries ai_spend_entries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_spend_entries
    ADD CONSTRAINT ai_spend_entries_pkey PRIMARY KEY (id);


--
-- Name: answer_record_uses answer_record_uses_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_record_uses
    ADD CONSTRAINT answer_record_uses_pkey PRIMARY KEY (id);


--
-- Name: answer_records answer_records_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_records
    ADD CONSTRAINT answer_records_pkey PRIMARY KEY (id);


--
-- Name: ar_internal_metadata ar_internal_metadata_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ar_internal_metadata
    ADD CONSTRAINT ar_internal_metadata_pkey PRIMARY KEY (key);


--
-- Name: artefacts artefacts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artefacts
    ADD CONSTRAINT artefacts_pkey PRIMARY KEY (id);


--
-- Name: authors authors_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.authors
    ADD CONSTRAINT authors_pkey PRIMARY KEY (id);


--
-- Name: book_genres book_genres_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.book_genres
    ADD CONSTRAINT book_genres_pkey PRIMARY KEY (id);


--
-- Name: books books_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.books
    ADD CONSTRAINT books_pkey PRIMARY KEY (id);


--
-- Name: chapters chapters_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chapters
    ADD CONSTRAINT chapters_pkey PRIMARY KEY (id);


--
-- Name: character_profiles character_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.character_profiles
    ADD CONSTRAINT character_profiles_pkey PRIMARY KEY (id);


--
-- Name: chats chats_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chats
    ADD CONSTRAINT chats_pkey PRIMARY KEY (id);


--
-- Name: chunk_extractions chunk_extractions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunk_extractions
    ADD CONSTRAINT chunk_extractions_pkey PRIMARY KEY (id);


--
-- Name: chunks chunks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunks
    ADD CONSTRAINT chunks_pkey PRIMARY KEY (id);


--
-- Name: corpus_summaries corpus_summaries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_summaries
    ADD CONSTRAINT corpus_summaries_pkey PRIMARY KEY (id);


--
-- Name: corpus_versions corpus_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_versions
    ADD CONSTRAINT corpus_versions_pkey PRIMARY KEY (id);


--
-- Name: deletion_requests deletion_requests_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.deletion_requests
    ADD CONSTRAINT deletion_requests_pkey PRIMARY KEY (id);


--
-- Name: entities entities_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entities
    ADD CONSTRAINT entities_pkey PRIMARY KEY (id);


--
-- Name: entity_aliases entity_aliases_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entity_aliases
    ADD CONSTRAINT entity_aliases_pkey PRIMARY KEY (id);


--
-- Name: entity_mentions entity_mentions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entity_mentions
    ADD CONSTRAINT entity_mentions_pkey PRIMARY KEY (id);


--
-- Name: exploration_events exploration_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT exploration_events_pkey PRIMARY KEY (id);


--
-- Name: genres genres_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.genres
    ADD CONSTRAINT genres_pkey PRIMARY KEY (id);


--
-- Name: graph_versions graph_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.graph_versions
    ADD CONSTRAINT graph_versions_pkey PRIMARY KEY (id);


--
-- Name: llm_calls llm_calls_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.llm_calls
    ADD CONSTRAINT llm_calls_pkey PRIMARY KEY (id);


--
-- Name: message_sources message_sources_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources
    ADD CONSTRAINT message_sources_pkey PRIMARY KEY (id);


--
-- Name: messages messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_pkey PRIMARY KEY (id);


--
-- Name: narrative_backbones narrative_backbones_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_backbones
    ADD CONSTRAINT narrative_backbones_pkey PRIMARY KEY (id);


--
-- Name: narrative_branch_points narrative_branch_points_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_branch_points
    ADD CONSTRAINT narrative_branch_points_pkey PRIMARY KEY (id);


--
-- Name: narrative_events narrative_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_events
    ADD CONSTRAINT narrative_events_pkey PRIMARY KEY (id);


--
-- Name: narrative_evidences narrative_evidences_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_evidences
    ADD CONSTRAINT narrative_evidences_pkey PRIMARY KEY (id);


--
-- Name: narrative_participants narrative_participants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_participants
    ADD CONSTRAINT narrative_participants_pkey PRIMARY KEY (id);


--
-- Name: notifications notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (id);


--
-- Name: pipeline_runs pipeline_runs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pipeline_runs
    ADD CONSTRAINT pipeline_runs_pkey PRIMARY KEY (id);


--
-- Name: predicates predicates_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.predicates
    ADD CONSTRAINT predicates_pkey PRIMARY KEY (id);


--
-- Name: relation_evidences relation_evidences_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relation_evidences
    ADD CONSTRAINT relation_evidences_pkey PRIMARY KEY (id);


--
-- Name: relations relations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relations
    ADD CONSTRAINT relations_pkey PRIMARY KEY (id);


--
-- Name: schema_migrations schema_migrations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.schema_migrations
    ADD CONSTRAINT schema_migrations_pkey PRIMARY KEY (version);


--
-- Name: solid_cable_messages solid_cable_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_cable_messages
    ADD CONSTRAINT solid_cable_messages_pkey PRIMARY KEY (id);


--
-- Name: solid_cache_entries solid_cache_entries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_cache_entries
    ADD CONSTRAINT solid_cache_entries_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_batch_executions solid_queue_batch_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_batch_executions
    ADD CONSTRAINT solid_queue_batch_executions_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_batches solid_queue_batches_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_batches
    ADD CONSTRAINT solid_queue_batches_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_blocked_executions solid_queue_blocked_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_blocked_executions
    ADD CONSTRAINT solid_queue_blocked_executions_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_claimed_executions solid_queue_claimed_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_claimed_executions
    ADD CONSTRAINT solid_queue_claimed_executions_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_failed_executions solid_queue_failed_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_failed_executions
    ADD CONSTRAINT solid_queue_failed_executions_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_jobs solid_queue_jobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_jobs
    ADD CONSTRAINT solid_queue_jobs_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_pauses solid_queue_pauses_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_pauses
    ADD CONSTRAINT solid_queue_pauses_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_processes solid_queue_processes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_processes
    ADD CONSTRAINT solid_queue_processes_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_ready_executions solid_queue_ready_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_ready_executions
    ADD CONSTRAINT solid_queue_ready_executions_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_recurring_executions solid_queue_recurring_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_recurring_executions
    ADD CONSTRAINT solid_queue_recurring_executions_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_recurring_tasks solid_queue_recurring_tasks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_recurring_tasks
    ADD CONSTRAINT solid_queue_recurring_tasks_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_scheduled_executions solid_queue_scheduled_executions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_scheduled_executions
    ADD CONSTRAINT solid_queue_scheduled_executions_pkey PRIMARY KEY (id);


--
-- Name: solid_queue_semaphores solid_queue_semaphores_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_semaphores
    ADD CONSTRAINT solid_queue_semaphores_pkey PRIMARY KEY (id);


--
-- Name: users_books users_books_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users_books
    ADD CONSTRAINT users_books_pkey PRIMARY KEY (id);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);


--
-- Name: idx_on_corpus_version_id_level_position_ffa426ff12; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_on_corpus_version_id_level_position_ffa426ff12 ON public.corpus_summaries USING btree (corpus_version_id, level, "position");


--
-- Name: idx_on_narrative_backbone_id_entity_id_83ac9c2096; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_narrative_backbone_id_entity_id_83ac9c2096 ON public.character_profiles USING btree (narrative_backbone_id, entity_id);


--
-- Name: idx_on_narrative_backbone_id_narrative_event_id_7c5c073822; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_narrative_backbone_id_narrative_event_id_7c5c073822 ON public.narrative_branch_points USING btree (narrative_backbone_id, narrative_event_id);


--
-- Name: idx_on_narrative_backbone_id_narrative_order_e97437f921; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_narrative_backbone_id_narrative_order_e97437f921 ON public.narrative_events USING btree (narrative_backbone_id, narrative_order);


--
-- Name: idx_on_narrative_backbone_id_rank_4cf56766a0; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_narrative_backbone_id_rank_4cf56766a0 ON public.narrative_branch_points USING btree (narrative_backbone_id, rank);


--
-- Name: idx_on_narrative_backbone_id_story_order_b30bdd479c; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_narrative_backbone_id_story_order_b30bdd479c ON public.narrative_events USING btree (narrative_backbone_id, story_order);


--
-- Name: idx_on_narrative_event_id_chunk_id_start_char_038c59ffda; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_narrative_event_id_chunk_id_start_char_038c59ffda ON public.narrative_evidences USING btree (narrative_event_id, chunk_id, start_char);


--
-- Name: idx_on_narrative_event_id_entity_id_role_9bc0c34b1a; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX idx_on_narrative_event_id_entity_id_role_9bc0c34b1a ON public.narrative_participants USING btree (narrative_event_id, entity_id, role);


--
-- Name: index_active_storage_attachments_on_blob_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_active_storage_attachments_on_blob_id ON public.active_storage_attachments USING btree (blob_id);


--
-- Name: index_active_storage_attachments_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_attachments_uniqueness ON public.active_storage_attachments USING btree (record_type, record_id, name, blob_id);


--
-- Name: index_active_storage_blobs_on_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_blobs_on_key ON public.active_storage_blobs USING btree (key);


--
-- Name: index_active_storage_variant_records_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_active_storage_variant_records_uniqueness ON public.active_storage_variant_records USING btree (blob_id, variation_digest);


--
-- Name: index_ai_budgets_on_code; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_ai_budgets_on_code ON public.ai_budgets USING btree (code);


--
-- Name: index_ai_spend_entries_on_adjusts_entry_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_spend_entries_on_adjusts_entry_id ON public.ai_spend_entries USING btree (adjusts_entry_id) WHERE (adjusts_entry_id IS NOT NULL);


--
-- Name: index_ai_spend_entries_on_ai_budget_id_and_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_spend_entries_on_ai_budget_id_and_status ON public.ai_spend_entries USING btree (ai_budget_id, status);


--
-- Name: index_ai_spend_entries_on_idempotency_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_ai_spend_entries_on_idempotency_key ON public.ai_spend_entries USING btree (idempotency_key);


--
-- Name: index_ai_spend_entries_on_message_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_spend_entries_on_message_id ON public.ai_spend_entries USING btree (message_id) WHERE (message_id IS NOT NULL);


--
-- Name: index_ai_spend_entries_on_pipeline_run_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_spend_entries_on_pipeline_run_id ON public.ai_spend_entries USING btree (pipeline_run_id) WHERE (pipeline_run_id IS NOT NULL);


--
-- Name: index_ai_spend_entries_provider_request; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_ai_spend_entries_provider_request ON public.ai_spend_entries USING btree (provider, provider_request_id) WHERE (provider_request_id IS NOT NULL);


--
-- Name: index_ai_spend_entries_reserved_age; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_ai_spend_entries_reserved_age ON public.ai_spend_entries USING btree (reserved_at) WHERE ((status)::text = 'reserved'::text);


--
-- Name: index_answer_record_uses_on_answer_record_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_answer_record_uses_on_answer_record_id ON public.answer_record_uses USING btree (answer_record_id);


--
-- Name: index_answer_record_uses_on_chat_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_answer_record_uses_on_chat_id ON public.answer_record_uses USING btree (chat_id);


--
-- Name: index_answer_record_uses_on_message_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_answer_record_uses_on_message_id ON public.answer_record_uses USING btree (message_id);


--
-- Name: index_answer_records_exact; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_answer_records_exact ON public.answer_records USING btree (graph_version_id, answer_prompt_sha256, question_sha256);


--
-- Name: index_answer_records_on_book_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_answer_records_on_book_id ON public.answer_records USING btree (book_id);


--
-- Name: index_answer_records_on_origin_message_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_answer_records_on_origin_message_id ON public.answer_records USING btree (origin_message_id);


--
-- Name: index_answer_records_on_question_embedding; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_answer_records_on_question_embedding ON public.answer_records USING hnsw (question_embedding public.vector_cosine_ops);


--
-- Name: index_artefacts_on_chat_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_artefacts_on_chat_id ON public.artefacts USING btree (chat_id);


--
-- Name: index_book_genres_on_book_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_book_genres_on_book_id ON public.book_genres USING btree (book_id);


--
-- Name: index_book_genres_on_genre_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_book_genres_on_genre_id ON public.book_genres USING btree (genre_id);


--
-- Name: index_books_on_author_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_books_on_author_id ON public.books USING btree (author_id);


--
-- Name: index_chapters_on_corpus_version_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chapters_on_corpus_version_id_and_id ON public.chapters USING btree (corpus_version_id, id);


--
-- Name: index_chapters_on_corpus_version_id_and_position; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chapters_on_corpus_version_id_and_position ON public.chapters USING btree (corpus_version_id, "position");


--
-- Name: index_chapters_on_parent_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chapters_on_parent_id ON public.chapters USING btree (parent_id);


--
-- Name: index_character_profiles_on_graph_version_id_and_entity_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_character_profiles_on_graph_version_id_and_entity_id ON public.character_profiles USING btree (graph_version_id, entity_id);


--
-- Name: index_character_profiles_on_llm_call_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_character_profiles_on_llm_call_id ON public.character_profiles USING btree (llm_call_id);


--
-- Name: index_chats_on_book_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chats_on_book_id ON public.chats USING btree (book_id);


--
-- Name: index_chats_on_book_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chats_on_book_id_and_id ON public.chats USING btree (book_id, id);


--
-- Name: index_chats_on_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chats_on_user_id ON public.chats USING btree (user_id);


--
-- Name: index_chunk_extractions_on_chunk_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chunk_extractions_on_chunk_id ON public.chunk_extractions USING btree (chunk_id);


--
-- Name: index_chunk_extractions_on_graph_id_chunk; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chunk_extractions_on_graph_id_chunk ON public.chunk_extractions USING btree (graph_version_id, id, chunk_id);


--
-- Name: index_chunk_extractions_on_graph_version_id_and_chunk_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chunk_extractions_on_graph_version_id_and_chunk_id ON public.chunk_extractions USING btree (graph_version_id, chunk_id);


--
-- Name: index_chunk_extractions_on_graph_version_id_and_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chunk_extractions_on_graph_version_id_and_status ON public.chunk_extractions USING btree (graph_version_id, status);


--
-- Name: index_chunk_extractions_on_llm_call_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chunk_extractions_on_llm_call_id ON public.chunk_extractions USING btree (llm_call_id);


--
-- Name: index_chunks_on_chapter_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chunks_on_chapter_id ON public.chunks USING btree (chapter_id);


--
-- Name: index_chunks_on_corpus_version_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chunks_on_corpus_version_id_and_id ON public.chunks USING btree (corpus_version_id, id);


--
-- Name: index_chunks_on_corpus_version_id_and_id_and_level; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chunks_on_corpus_version_id_and_id_and_level ON public.chunks USING btree (corpus_version_id, id, level);


--
-- Name: index_chunks_on_corpus_version_id_and_level_and_position; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_chunks_on_corpus_version_id_and_level_and_position ON public.chunks USING btree (corpus_version_id, level, "position");


--
-- Name: index_chunks_on_embedding_hnsw; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chunks_on_embedding_hnsw ON public.chunks USING hnsw (embedding public.vector_cosine_ops) WHERE (embedding IS NOT NULL);


--
-- Name: index_chunks_on_parent_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chunks_on_parent_id ON public.chunks USING btree (parent_id);


--
-- Name: index_chunks_on_search_vector; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_chunks_on_search_vector ON public.chunks USING gin (search_vector);


--
-- Name: index_corpus_summaries_on_corpus_version_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_corpus_summaries_on_corpus_version_id_and_id ON public.corpus_summaries USING btree (corpus_version_id, id);


--
-- Name: index_corpus_summaries_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_corpus_summaries_uniqueness ON public.corpus_summaries USING btree (corpus_version_id, prompt_sha256, level, chapter_id, chunk_id) NULLS NOT DISTINCT;


--
-- Name: index_corpus_versions_on_book_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_corpus_versions_on_book_id_and_id ON public.corpus_versions USING btree (book_id, id);


--
-- Name: index_corpus_versions_on_book_id_and_version; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_corpus_versions_on_book_id_and_version ON public.corpus_versions USING btree (book_id, version);


--
-- Name: index_corpus_versions_on_pipeline_run_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_corpus_versions_on_pipeline_run_id ON public.corpus_versions USING btree (pipeline_run_id);


--
-- Name: index_deletion_requests_on_book_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_deletion_requests_on_book_id ON public.deletion_requests USING btree (book_id);


--
-- Name: index_deletion_requests_on_processed_by_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_deletion_requests_on_processed_by_id ON public.deletion_requests USING btree (processed_by_id);


--
-- Name: index_deletion_requests_on_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_deletion_requests_on_user_id ON public.deletion_requests USING btree (user_id);


--
-- Name: index_deletion_requests_one_pending_per_book; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_deletion_requests_one_pending_per_book ON public.deletion_requests USING btree (book_id) WHERE ((status)::text = 'pending'::text);


--
-- Name: index_entities_on_graph_type_normalized_name; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_entities_on_graph_type_normalized_name ON public.entities USING btree (graph_version_id, entity_type, normalized_name);


--
-- Name: index_entities_on_graph_version_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_entities_on_graph_version_id_and_id ON public.entities USING btree (graph_version_id, id);


--
-- Name: index_entity_aliases_lookup; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_entity_aliases_lookup ON public.entity_aliases USING btree (graph_version_id, normalized_alias);


--
-- Name: index_entity_aliases_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_entity_aliases_uniqueness ON public.entity_aliases USING btree (graph_version_id, entity_id, normalized_alias);


--
-- Name: index_entity_mentions_on_chunk_extraction_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_entity_mentions_on_chunk_extraction_id ON public.entity_mentions USING btree (chunk_extraction_id);


--
-- Name: index_entity_mentions_on_chunk_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_entity_mentions_on_chunk_id ON public.entity_mentions USING btree (chunk_id);


--
-- Name: index_entity_mentions_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_entity_mentions_uniqueness ON public.entity_mentions USING btree (entity_id, chunk_id, start_char, end_char);


--
-- Name: index_exploration_events_on_chat_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_exploration_events_on_chat_id ON public.exploration_events USING btree (chat_id);


--
-- Name: index_exploration_events_on_entity_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_exploration_events_on_entity_id ON public.exploration_events USING btree (entity_id);


--
-- Name: index_exploration_events_on_graph_version_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_exploration_events_on_graph_version_id ON public.exploration_events USING btree (graph_version_id);


--
-- Name: index_exploration_events_on_message_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_exploration_events_on_message_id ON public.exploration_events USING btree (message_id);


--
-- Name: index_exploration_events_on_relation_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_exploration_events_on_relation_id ON public.exploration_events USING btree (relation_id);


--
-- Name: index_exploration_events_on_user_id_and_book_id_and_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_exploration_events_on_user_id_and_book_id_and_created_at ON public.exploration_events USING btree (user_id, book_id, created_at);


--
-- Name: index_graph_versions_on_book_id_corpus; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_graph_versions_on_book_id_corpus ON public.graph_versions USING btree (book_id, id, corpus_version_id);


--
-- Name: index_graph_versions_on_corpus_version_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_graph_versions_on_corpus_version_id ON public.graph_versions USING btree (corpus_version_id);


--
-- Name: index_graph_versions_on_id_corpus_run; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_graph_versions_on_id_corpus_run ON public.graph_versions USING btree (id, corpus_version_id, pipeline_run_id);


--
-- Name: index_graph_versions_on_pipeline_run_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_graph_versions_on_pipeline_run_id ON public.graph_versions USING btree (pipeline_run_id);


--
-- Name: index_graph_versions_one_active_per_book; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_graph_versions_one_active_per_book ON public.graph_versions USING btree (book_id) WHERE ((activation_state)::text = 'active'::text);


--
-- Name: index_llm_calls_on_pipeline_run_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_llm_calls_on_pipeline_run_id_and_id ON public.llm_calls USING btree (pipeline_run_id, id);


--
-- Name: index_llm_calls_on_pipeline_run_id_and_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_llm_calls_on_pipeline_run_id_and_status ON public.llm_calls USING btree (pipeline_run_id, status);


--
-- Name: index_llm_calls_on_request_sha256; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_llm_calls_on_request_sha256 ON public.llm_calls USING btree (request_sha256);


--
-- Name: index_message_sources_on_book_id_and_chat_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_message_sources_on_book_id_and_chat_id ON public.message_sources USING btree (book_id, chat_id);


--
-- Name: index_message_sources_on_chunk_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_message_sources_on_chunk_id ON public.message_sources USING btree (chunk_id);


--
-- Name: index_message_sources_on_graph_version_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_message_sources_on_graph_version_id ON public.message_sources USING btree (graph_version_id);


--
-- Name: index_message_sources_on_message_and_chunk; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_message_sources_on_message_and_chunk ON public.message_sources USING btree (message_id, chunk_id) WHERE (chunk_id IS NOT NULL);


--
-- Name: index_message_sources_on_message_and_relation; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_message_sources_on_message_and_relation ON public.message_sources USING btree (message_id, relation_id) WHERE (relation_id IS NOT NULL);


--
-- Name: index_message_sources_on_message_and_summary; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_message_sources_on_message_and_summary ON public.message_sources USING btree (message_id, corpus_summary_id) WHERE (corpus_summary_id IS NOT NULL);


--
-- Name: index_message_sources_on_message_id_and_rank; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_message_sources_on_message_id_and_rank ON public.message_sources USING btree (message_id, rank);


--
-- Name: index_message_sources_on_relation_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_message_sources_on_relation_id ON public.message_sources USING btree (relation_id);


--
-- Name: index_messages_on_chat_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_messages_on_chat_id ON public.messages USING btree (chat_id);


--
-- Name: index_messages_on_chat_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_messages_on_chat_id_and_id ON public.messages USING btree (chat_id, id);


--
-- Name: index_narrative_backbones_on_book_id_and_version; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_narrative_backbones_on_book_id_and_version ON public.narrative_backbones USING btree (book_id, version);


--
-- Name: index_narrative_backbones_on_graph_version_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_backbones_on_graph_version_id ON public.narrative_backbones USING btree (graph_version_id);


--
-- Name: index_narrative_backbones_on_id_and_corpus_version_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_narrative_backbones_on_id_and_corpus_version_id ON public.narrative_backbones USING btree (id, corpus_version_id);


--
-- Name: index_narrative_backbones_on_id_and_graph_version_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_narrative_backbones_on_id_and_graph_version_id ON public.narrative_backbones USING btree (id, graph_version_id);


--
-- Name: index_narrative_backbones_on_pipeline_run_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_narrative_backbones_on_pipeline_run_id ON public.narrative_backbones USING btree (pipeline_run_id);


--
-- Name: index_narrative_backbones_one_active_per_book; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_narrative_backbones_one_active_per_book ON public.narrative_backbones USING btree (book_id) WHERE ((activation_state)::text = 'active'::text);


--
-- Name: index_narrative_branch_points_on_llm_call_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_branch_points_on_llm_call_id ON public.narrative_branch_points USING btree (llm_call_id);


--
-- Name: index_narrative_events_on_chapter_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_events_on_chapter_id ON public.narrative_events USING btree (chapter_id);


--
-- Name: index_narrative_events_on_episode_chunk_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_events_on_episode_chunk_id ON public.narrative_events USING btree (episode_chunk_id);


--
-- Name: index_narrative_events_on_id_and_narrative_backbone_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_narrative_events_on_id_and_narrative_backbone_id ON public.narrative_events USING btree (id, narrative_backbone_id);


--
-- Name: index_narrative_events_on_narrative_backbone_id_and_stable_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_narrative_events_on_narrative_backbone_id_and_stable_key ON public.narrative_events USING btree (narrative_backbone_id, stable_key);


--
-- Name: index_narrative_evidences_on_chunk_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_evidences_on_chunk_id ON public.narrative_evidences USING btree (chunk_id);


--
-- Name: index_narrative_evidences_on_llm_call_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_evidences_on_llm_call_id ON public.narrative_evidences USING btree (llm_call_id);


--
-- Name: index_narrative_evidences_on_narrative_backbone_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_evidences_on_narrative_backbone_id ON public.narrative_evidences USING btree (narrative_backbone_id);


--
-- Name: index_narrative_participants_on_graph_version_id_and_entity_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_participants_on_graph_version_id_and_entity_id ON public.narrative_participants USING btree (graph_version_id, entity_id);


--
-- Name: index_narrative_participants_on_narrative_backbone_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_narrative_participants_on_narrative_backbone_id ON public.narrative_participants USING btree (narrative_backbone_id);


--
-- Name: index_notifications_on_user_id_and_read_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_notifications_on_user_id_and_read_at ON public.notifications USING btree (user_id, read_at);


--
-- Name: index_pipeline_runs_on_corpus_version_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_pipeline_runs_on_corpus_version_id_and_id ON public.pipeline_runs USING btree (corpus_version_id, id);


--
-- Name: index_pipeline_runs_on_corpus_version_id_and_id_and_kind; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_pipeline_runs_on_corpus_version_id_and_id_and_kind ON public.pipeline_runs USING btree (corpus_version_id, id, kind);


--
-- Name: index_pipeline_runs_one_open_per_kind; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_pipeline_runs_one_open_per_kind ON public.pipeline_runs USING btree (corpus_version_id, kind) WHERE ((status)::text = ANY (ARRAY[('running'::character varying)::text, ('paused'::character varying)::text]));


--
-- Name: index_predicates_on_code; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_predicates_on_code ON public.predicates USING btree (code);


--
-- Name: index_relation_evidences_on_chunk_extraction_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_relation_evidences_on_chunk_extraction_id ON public.relation_evidences USING btree (chunk_extraction_id);


--
-- Name: index_relation_evidences_on_chunk_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_relation_evidences_on_chunk_id ON public.relation_evidences USING btree (chunk_id);


--
-- Name: index_relation_evidences_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_relation_evidences_uniqueness ON public.relation_evidences USING btree (relation_id, chunk_id, start_char, end_char);


--
-- Name: index_relations_on_graph_version_id_and_confidence_score; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_relations_on_graph_version_id_and_confidence_score ON public.relations USING btree (graph_version_id, confidence_score);


--
-- Name: index_relations_on_graph_version_id_and_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_relations_on_graph_version_id_and_id ON public.relations USING btree (graph_version_id, id);


--
-- Name: index_relations_on_graph_version_id_and_object_entity_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_relations_on_graph_version_id_and_object_entity_id ON public.relations USING btree (graph_version_id, object_entity_id);


--
-- Name: index_relations_on_predicate_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_relations_on_predicate_id ON public.relations USING btree (predicate_id);


--
-- Name: index_relations_uniqueness; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_relations_uniqueness ON public.relations USING btree (graph_version_id, subject_entity_id, predicate_id, object_entity_id);


--
-- Name: index_solid_cable_messages_on_channel_hash; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_cable_messages_on_channel_hash ON public.solid_cable_messages USING btree (channel_hash);


--
-- Name: index_solid_cable_messages_on_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_cable_messages_on_created_at ON public.solid_cable_messages USING btree (created_at);


--
-- Name: index_solid_cache_entries_on_byte_size; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_cache_entries_on_byte_size ON public.solid_cache_entries USING btree (byte_size);


--
-- Name: index_solid_cache_entries_on_key_hash; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_cache_entries_on_key_hash ON public.solid_cache_entries USING btree (key_hash);


--
-- Name: index_solid_cache_entries_on_key_hash_and_byte_size; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_cache_entries_on_key_hash_and_byte_size ON public.solid_cache_entries USING btree (key_hash, byte_size);


--
-- Name: index_solid_queue_batch_executions_on_batch_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_batch_executions_on_batch_id ON public.solid_queue_batch_executions USING btree (batch_id);


--
-- Name: index_solid_queue_batch_executions_on_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_batch_executions_on_job_id ON public.solid_queue_batch_executions USING btree (job_id);


--
-- Name: index_solid_queue_batches_on_active_job_batch_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_batches_on_active_job_batch_id ON public.solid_queue_batches USING btree (active_job_batch_id);


--
-- Name: index_solid_queue_batches_on_finished_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_batches_on_finished_at ON public.solid_queue_batches USING btree (finished_at);


--
-- Name: index_solid_queue_blocked_executions_for_maintenance; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_blocked_executions_for_maintenance ON public.solid_queue_blocked_executions USING btree (expires_at, concurrency_key);


--
-- Name: index_solid_queue_blocked_executions_for_release; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_blocked_executions_for_release ON public.solid_queue_blocked_executions USING btree (concurrency_key, priority, job_id);


--
-- Name: index_solid_queue_blocked_executions_on_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_blocked_executions_on_job_id ON public.solid_queue_blocked_executions USING btree (job_id);


--
-- Name: index_solid_queue_claimed_executions_on_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_claimed_executions_on_job_id ON public.solid_queue_claimed_executions USING btree (job_id);


--
-- Name: index_solid_queue_claimed_executions_on_process_id_and_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_claimed_executions_on_process_id_and_job_id ON public.solid_queue_claimed_executions USING btree (process_id, job_id);


--
-- Name: index_solid_queue_dispatch_all; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_dispatch_all ON public.solid_queue_scheduled_executions USING btree (scheduled_at, priority, job_id);


--
-- Name: index_solid_queue_failed_executions_on_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_failed_executions_on_job_id ON public.solid_queue_failed_executions USING btree (job_id);


--
-- Name: index_solid_queue_jobs_for_alerting; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_jobs_for_alerting ON public.solid_queue_jobs USING btree (scheduled_at, finished_at);


--
-- Name: index_solid_queue_jobs_for_filtering; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_jobs_for_filtering ON public.solid_queue_jobs USING btree (queue_name, finished_at);


--
-- Name: index_solid_queue_jobs_on_active_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_jobs_on_active_job_id ON public.solid_queue_jobs USING btree (active_job_id);


--
-- Name: index_solid_queue_jobs_on_batch_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_jobs_on_batch_id ON public.solid_queue_jobs USING btree (batch_id);


--
-- Name: index_solid_queue_jobs_on_class_name; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_jobs_on_class_name ON public.solid_queue_jobs USING btree (class_name);


--
-- Name: index_solid_queue_jobs_on_finished_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_jobs_on_finished_at ON public.solid_queue_jobs USING btree (finished_at);


--
-- Name: index_solid_queue_pauses_on_queue_name; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_pauses_on_queue_name ON public.solid_queue_pauses USING btree (queue_name);


--
-- Name: index_solid_queue_poll_all; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_poll_all ON public.solid_queue_ready_executions USING btree (priority, job_id);


--
-- Name: index_solid_queue_poll_by_queue; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_poll_by_queue ON public.solid_queue_ready_executions USING btree (queue_name, priority, job_id);


--
-- Name: index_solid_queue_processes_on_last_heartbeat_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_processes_on_last_heartbeat_at ON public.solid_queue_processes USING btree (last_heartbeat_at);


--
-- Name: index_solid_queue_processes_on_name_and_supervisor_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_processes_on_name_and_supervisor_id ON public.solid_queue_processes USING btree (name, supervisor_id);


--
-- Name: index_solid_queue_processes_on_supervisor_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_processes_on_supervisor_id ON public.solid_queue_processes USING btree (supervisor_id);


--
-- Name: index_solid_queue_ready_executions_on_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_ready_executions_on_job_id ON public.solid_queue_ready_executions USING btree (job_id);


--
-- Name: index_solid_queue_recurring_executions_on_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_recurring_executions_on_job_id ON public.solid_queue_recurring_executions USING btree (job_id);


--
-- Name: index_solid_queue_recurring_executions_on_task_key_and_run_at; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_recurring_executions_on_task_key_and_run_at ON public.solid_queue_recurring_executions USING btree (task_key, run_at);


--
-- Name: index_solid_queue_recurring_tasks_on_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_recurring_tasks_on_key ON public.solid_queue_recurring_tasks USING btree (key);


--
-- Name: index_solid_queue_recurring_tasks_on_static; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_recurring_tasks_on_static ON public.solid_queue_recurring_tasks USING btree (static);


--
-- Name: index_solid_queue_scheduled_executions_on_job_id; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_scheduled_executions_on_job_id ON public.solid_queue_scheduled_executions USING btree (job_id);


--
-- Name: index_solid_queue_semaphores_on_expires_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_semaphores_on_expires_at ON public.solid_queue_semaphores USING btree (expires_at);


--
-- Name: index_solid_queue_semaphores_on_key; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_solid_queue_semaphores_on_key ON public.solid_queue_semaphores USING btree (key);


--
-- Name: index_solid_queue_semaphores_on_key_and_value; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_solid_queue_semaphores_on_key_and_value ON public.solid_queue_semaphores USING btree (key, value);


--
-- Name: index_users_books_on_book_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_users_books_on_book_id ON public.users_books USING btree (book_id);


--
-- Name: index_users_books_on_user_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX index_users_books_on_user_id ON public.users_books USING btree (user_id);


--
-- Name: index_users_on_email; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_users_on_email ON public.users USING btree (email);


--
-- Name: index_users_on_reset_password_token; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX index_users_on_reset_password_token ON public.users USING btree (reset_password_token);


--
-- Name: ai_budgets ai_budgets_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ai_budgets_guard BEFORE INSERT OR DELETE OR UPDATE ON public.ai_budgets FOR EACH ROW EXECUTE FUNCTION public.roman_guard_ai_budget();

ALTER TABLE public.ai_budgets ENABLE ALWAYS TRIGGER ai_budgets_guard;


--
-- Name: ai_budgets ai_budgets_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ai_budgets_no_truncate BEFORE TRUNCATE ON public.ai_budgets FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.ai_budgets ENABLE ALWAYS TRIGGER ai_budgets_no_truncate;


--
-- Name: ai_spend_entries ai_spend_entries_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ai_spend_entries_guard BEFORE INSERT OR DELETE OR UPDATE ON public.ai_spend_entries FOR EACH ROW EXECUTE FUNCTION public.roman_guard_spend_entry();

ALTER TABLE public.ai_spend_entries ENABLE ALWAYS TRIGGER ai_spend_entries_guard;


--
-- Name: ai_spend_entries ai_spend_entries_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ai_spend_entries_no_truncate BEFORE TRUNCATE ON public.ai_spend_entries FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.ai_spend_entries ENABLE ALWAYS TRIGGER ai_spend_entries_no_truncate;


--
-- Name: answer_records answer_records_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER answer_records_guard BEFORE INSERT OR DELETE OR UPDATE ON public.answer_records FOR EACH ROW EXECUTE FUNCTION public.roman_guard_answer_record();

ALTER TABLE public.answer_records ENABLE ALWAYS TRIGGER answer_records_guard;


--
-- Name: answer_records answer_records_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER answer_records_no_truncate BEFORE TRUNCATE ON public.answer_records FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.answer_records ENABLE ALWAYS TRIGGER answer_records_no_truncate;


--
-- Name: chapters chapters_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chapters_guard BEFORE INSERT OR DELETE OR UPDATE ON public.chapters FOR EACH ROW EXECUTE FUNCTION public.roman_guard_corpus_child();

ALTER TABLE public.chapters ENABLE ALWAYS TRIGGER chapters_guard;


--
-- Name: chapters chapters_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chapters_no_truncate BEFORE TRUNCATE ON public.chapters FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.chapters ENABLE ALWAYS TRIGGER chapters_no_truncate;


--
-- Name: character_profiles character_profiles_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER character_profiles_guard BEFORE INSERT OR DELETE OR UPDATE ON public.character_profiles FOR EACH ROW EXECUTE FUNCTION public.roman_guard_narrative_child();

ALTER TABLE public.character_profiles ENABLE ALWAYS TRIGGER character_profiles_guard;


--
-- Name: character_profiles character_profiles_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER character_profiles_no_truncate BEFORE TRUNCATE ON public.character_profiles FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.character_profiles ENABLE ALWAYS TRIGGER character_profiles_no_truncate;


--
-- Name: chunk_extractions chunk_extractions_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chunk_extractions_guard BEFORE INSERT OR DELETE OR UPDATE ON public.chunk_extractions FOR EACH ROW EXECUTE FUNCTION public.roman_guard_graph_child();

ALTER TABLE public.chunk_extractions ENABLE ALWAYS TRIGGER chunk_extractions_guard;


--
-- Name: chunk_extractions chunk_extractions_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chunk_extractions_no_truncate BEFORE TRUNCATE ON public.chunk_extractions FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.chunk_extractions ENABLE ALWAYS TRIGGER chunk_extractions_no_truncate;


--
-- Name: chunks chunks_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chunks_guard BEFORE INSERT OR DELETE OR UPDATE ON public.chunks FOR EACH ROW EXECUTE FUNCTION public.roman_guard_corpus_child();

ALTER TABLE public.chunks ENABLE ALWAYS TRIGGER chunks_guard;


--
-- Name: chunks chunks_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER chunks_no_truncate BEFORE TRUNCATE ON public.chunks FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.chunks ENABLE ALWAYS TRIGGER chunks_no_truncate;


--
-- Name: corpus_summaries corpus_summaries_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER corpus_summaries_guard BEFORE INSERT OR DELETE OR UPDATE ON public.corpus_summaries FOR EACH ROW EXECUTE FUNCTION public.roman_guard_corpus_summary();

ALTER TABLE public.corpus_summaries ENABLE ALWAYS TRIGGER corpus_summaries_guard;


--
-- Name: corpus_summaries corpus_summaries_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER corpus_summaries_no_truncate BEFORE TRUNCATE ON public.corpus_summaries FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.corpus_summaries ENABLE ALWAYS TRIGGER corpus_summaries_no_truncate;


--
-- Name: corpus_versions corpus_versions_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER corpus_versions_guard BEFORE INSERT OR DELETE OR UPDATE ON public.corpus_versions FOR EACH ROW EXECUTE FUNCTION public.roman_guard_corpus_version();

ALTER TABLE public.corpus_versions ENABLE ALWAYS TRIGGER corpus_versions_guard;


--
-- Name: corpus_versions corpus_versions_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER corpus_versions_no_truncate BEFORE TRUNCATE ON public.corpus_versions FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.corpus_versions ENABLE ALWAYS TRIGGER corpus_versions_no_truncate;


--
-- Name: entities entities_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER entities_guard BEFORE INSERT OR DELETE OR UPDATE ON public.entities FOR EACH ROW EXECUTE FUNCTION public.roman_guard_graph_child();

ALTER TABLE public.entities ENABLE ALWAYS TRIGGER entities_guard;


--
-- Name: entities entities_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER entities_no_truncate BEFORE TRUNCATE ON public.entities FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.entities ENABLE ALWAYS TRIGGER entities_no_truncate;


--
-- Name: entity_aliases entity_aliases_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER entity_aliases_guard BEFORE INSERT OR DELETE OR UPDATE ON public.entity_aliases FOR EACH ROW EXECUTE FUNCTION public.roman_guard_graph_child();

ALTER TABLE public.entity_aliases ENABLE ALWAYS TRIGGER entity_aliases_guard;


--
-- Name: entity_aliases entity_aliases_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER entity_aliases_no_truncate BEFORE TRUNCATE ON public.entity_aliases FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.entity_aliases ENABLE ALWAYS TRIGGER entity_aliases_no_truncate;


--
-- Name: entity_mentions entity_mentions_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER entity_mentions_guard BEFORE INSERT OR DELETE OR UPDATE ON public.entity_mentions FOR EACH ROW EXECUTE FUNCTION public.roman_guard_graph_child();

ALTER TABLE public.entity_mentions ENABLE ALWAYS TRIGGER entity_mentions_guard;


--
-- Name: entity_mentions entity_mentions_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER entity_mentions_no_truncate BEFORE TRUNCATE ON public.entity_mentions FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.entity_mentions ENABLE ALWAYS TRIGGER entity_mentions_no_truncate;


--
-- Name: exploration_events exploration_events_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER exploration_events_guard BEFORE INSERT OR DELETE OR UPDATE ON public.exploration_events FOR EACH ROW EXECUTE FUNCTION public.roman_guard_exploration_event();

ALTER TABLE public.exploration_events ENABLE ALWAYS TRIGGER exploration_events_guard;


--
-- Name: exploration_events exploration_events_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER exploration_events_no_truncate BEFORE TRUNCATE ON public.exploration_events FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.exploration_events ENABLE ALWAYS TRIGGER exploration_events_no_truncate;


--
-- Name: graph_versions graph_versions_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER graph_versions_guard BEFORE INSERT OR DELETE OR UPDATE ON public.graph_versions FOR EACH ROW EXECUTE FUNCTION public.roman_guard_graph_version();

ALTER TABLE public.graph_versions ENABLE ALWAYS TRIGGER graph_versions_guard;


--
-- Name: graph_versions graph_versions_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER graph_versions_no_truncate BEFORE TRUNCATE ON public.graph_versions FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.graph_versions ENABLE ALWAYS TRIGGER graph_versions_no_truncate;


--
-- Name: llm_calls llm_calls_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER llm_calls_guard BEFORE INSERT OR DELETE OR UPDATE ON public.llm_calls FOR EACH ROW EXECUTE FUNCTION public.roman_guard_llm_call();

ALTER TABLE public.llm_calls ENABLE ALWAYS TRIGGER llm_calls_guard;


--
-- Name: llm_calls llm_calls_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER llm_calls_no_truncate BEFORE TRUNCATE ON public.llm_calls FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.llm_calls ENABLE ALWAYS TRIGGER llm_calls_no_truncate;


--
-- Name: narrative_backbones narrative_backbones_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_backbones_guard BEFORE INSERT OR DELETE OR UPDATE ON public.narrative_backbones FOR EACH ROW EXECUTE FUNCTION public.roman_guard_narrative_backbone();

ALTER TABLE public.narrative_backbones ENABLE ALWAYS TRIGGER narrative_backbones_guard;


--
-- Name: narrative_backbones narrative_backbones_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_backbones_no_truncate BEFORE TRUNCATE ON public.narrative_backbones FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.narrative_backbones ENABLE ALWAYS TRIGGER narrative_backbones_no_truncate;


--
-- Name: narrative_branch_points narrative_branch_points_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_branch_points_guard BEFORE INSERT OR DELETE OR UPDATE ON public.narrative_branch_points FOR EACH ROW EXECUTE FUNCTION public.roman_guard_narrative_child();

ALTER TABLE public.narrative_branch_points ENABLE ALWAYS TRIGGER narrative_branch_points_guard;


--
-- Name: narrative_branch_points narrative_branch_points_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_branch_points_no_truncate BEFORE TRUNCATE ON public.narrative_branch_points FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.narrative_branch_points ENABLE ALWAYS TRIGGER narrative_branch_points_no_truncate;


--
-- Name: narrative_events narrative_events_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_events_guard BEFORE INSERT OR DELETE OR UPDATE ON public.narrative_events FOR EACH ROW EXECUTE FUNCTION public.roman_guard_narrative_child();

ALTER TABLE public.narrative_events ENABLE ALWAYS TRIGGER narrative_events_guard;


--
-- Name: narrative_events narrative_events_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_events_no_truncate BEFORE TRUNCATE ON public.narrative_events FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.narrative_events ENABLE ALWAYS TRIGGER narrative_events_no_truncate;


--
-- Name: narrative_evidences narrative_evidences_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_evidences_guard BEFORE INSERT OR DELETE OR UPDATE ON public.narrative_evidences FOR EACH ROW EXECUTE FUNCTION public.roman_guard_narrative_child();

ALTER TABLE public.narrative_evidences ENABLE ALWAYS TRIGGER narrative_evidences_guard;


--
-- Name: narrative_evidences narrative_evidences_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_evidences_no_truncate BEFORE TRUNCATE ON public.narrative_evidences FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.narrative_evidences ENABLE ALWAYS TRIGGER narrative_evidences_no_truncate;


--
-- Name: narrative_participants narrative_participants_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_participants_guard BEFORE INSERT OR DELETE OR UPDATE ON public.narrative_participants FOR EACH ROW EXECUTE FUNCTION public.roman_guard_narrative_child();

ALTER TABLE public.narrative_participants ENABLE ALWAYS TRIGGER narrative_participants_guard;


--
-- Name: narrative_participants narrative_participants_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER narrative_participants_no_truncate BEFORE TRUNCATE ON public.narrative_participants FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.narrative_participants ENABLE ALWAYS TRIGGER narrative_participants_no_truncate;


--
-- Name: pipeline_runs pipeline_runs_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER pipeline_runs_guard BEFORE INSERT OR DELETE OR UPDATE ON public.pipeline_runs FOR EACH ROW EXECUTE FUNCTION public.roman_guard_pipeline_run();

ALTER TABLE public.pipeline_runs ENABLE ALWAYS TRIGGER pipeline_runs_guard;


--
-- Name: pipeline_runs pipeline_runs_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER pipeline_runs_no_truncate BEFORE TRUNCATE ON public.pipeline_runs FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.pipeline_runs ENABLE ALWAYS TRIGGER pipeline_runs_no_truncate;


--
-- Name: relation_evidences relation_evidences_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER relation_evidences_guard BEFORE INSERT OR DELETE OR UPDATE ON public.relation_evidences FOR EACH ROW EXECUTE FUNCTION public.roman_guard_graph_child();

ALTER TABLE public.relation_evidences ENABLE ALWAYS TRIGGER relation_evidences_guard;


--
-- Name: relation_evidences relation_evidences_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER relation_evidences_no_truncate BEFORE TRUNCATE ON public.relation_evidences FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.relation_evidences ENABLE ALWAYS TRIGGER relation_evidences_no_truncate;


--
-- Name: relations relations_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER relations_guard BEFORE INSERT OR DELETE OR UPDATE ON public.relations FOR EACH ROW EXECUTE FUNCTION public.roman_guard_graph_child();

ALTER TABLE public.relations ENABLE ALWAYS TRIGGER relations_guard;


--
-- Name: relations relations_no_truncate; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER relations_no_truncate BEFORE TRUNCATE ON public.relations FOR EACH STATEMENT EXECUTE FUNCTION public.roman_forbid_truncate();

ALTER TABLE public.relations ENABLE ALWAYS TRIGGER relations_no_truncate;


--
-- Name: ai_spend_entries fk_ai_spend_entries_adjusts; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_spend_entries
    ADD CONSTRAINT fk_ai_spend_entries_adjusts FOREIGN KEY (adjusts_entry_id) REFERENCES public.ai_spend_entries(id);


--
-- Name: ai_spend_entries fk_ai_spend_entries_llm_call; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_spend_entries
    ADD CONSTRAINT fk_ai_spend_entries_llm_call FOREIGN KEY (llm_call_id) REFERENCES public.llm_calls(id);


--
-- Name: ai_spend_entries fk_ai_spend_entries_pipeline_run; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_spend_entries
    ADD CONSTRAINT fk_ai_spend_entries_pipeline_run FOREIGN KEY (pipeline_run_id) REFERENCES public.pipeline_runs(id);


--
-- Name: answer_record_uses fk_answer_record_uses_message; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_record_uses
    ADD CONSTRAINT fk_answer_record_uses_message FOREIGN KEY (chat_id, message_id) REFERENCES public.messages(chat_id, id) ON DELETE CASCADE;


--
-- Name: answer_records fk_answer_records_graph_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_records
    ADD CONSTRAINT fk_answer_records_graph_version FOREIGN KEY (book_id, graph_version_id, corpus_version_id) REFERENCES public.graph_versions(book_id, id, corpus_version_id);


--
-- Name: character_profiles fk_character_profiles_backbone; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.character_profiles
    ADD CONSTRAINT fk_character_profiles_backbone FOREIGN KEY (narrative_backbone_id, graph_version_id) REFERENCES public.narrative_backbones(id, graph_version_id);


--
-- Name: character_profiles fk_character_profiles_entity; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.character_profiles
    ADD CONSTRAINT fk_character_profiles_entity FOREIGN KEY (graph_version_id, entity_id) REFERENCES public.entities(graph_version_id, id);


--
-- Name: character_profiles fk_character_profiles_llm_call; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.character_profiles
    ADD CONSTRAINT fk_character_profiles_llm_call FOREIGN KEY (llm_call_id) REFERENCES public.llm_calls(id);


--
-- Name: chunk_extractions fk_chunk_extractions_chunk; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunk_extractions
    ADD CONSTRAINT fk_chunk_extractions_chunk FOREIGN KEY (corpus_version_id, chunk_id, chunk_level) REFERENCES public.chunks(corpus_version_id, id, level);


--
-- Name: chunk_extractions fk_chunk_extractions_graph_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunk_extractions
    ADD CONSTRAINT fk_chunk_extractions_graph_version FOREIGN KEY (graph_version_id, corpus_version_id, pipeline_run_id) REFERENCES public.graph_versions(id, corpus_version_id, pipeline_run_id);


--
-- Name: chunk_extractions fk_chunk_extractions_llm_call; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunk_extractions
    ADD CONSTRAINT fk_chunk_extractions_llm_call FOREIGN KEY (pipeline_run_id, llm_call_id) REFERENCES public.llm_calls(pipeline_run_id, id);


--
-- Name: chunks fk_chunks_chapter; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunks
    ADD CONSTRAINT fk_chunks_chapter FOREIGN KEY (corpus_version_id, chapter_id) REFERENCES public.chapters(corpus_version_id, id) ON DELETE CASCADE;


--
-- Name: chunks fk_chunks_corpus_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunks
    ADD CONSTRAINT fk_chunks_corpus_version FOREIGN KEY (corpus_version_id) REFERENCES public.corpus_versions(id) ON DELETE CASCADE;


--
-- Name: chunks fk_chunks_parent; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chunks
    ADD CONSTRAINT fk_chunks_parent FOREIGN KEY (corpus_version_id, parent_id, parent_level) REFERENCES public.chunks(corpus_version_id, id, level) ON DELETE CASCADE;


--
-- Name: corpus_summaries fk_corpus_summaries_chapter; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_summaries
    ADD CONSTRAINT fk_corpus_summaries_chapter FOREIGN KEY (corpus_version_id, chapter_id) REFERENCES public.chapters(corpus_version_id, id);


--
-- Name: corpus_summaries fk_corpus_summaries_chunk; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_summaries
    ADD CONSTRAINT fk_corpus_summaries_chunk FOREIGN KEY (corpus_version_id, chunk_id, chunk_level) REFERENCES public.chunks(corpus_version_id, id, level);


--
-- Name: corpus_summaries fk_corpus_summaries_corpus_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_summaries
    ADD CONSTRAINT fk_corpus_summaries_corpus_version FOREIGN KEY (corpus_version_id) REFERENCES public.corpus_versions(id);


--
-- Name: corpus_summaries fk_corpus_summaries_llm_call; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_summaries
    ADD CONSTRAINT fk_corpus_summaries_llm_call FOREIGN KEY (llm_call_id) REFERENCES public.llm_calls(id);


--
-- Name: corpus_summaries fk_corpus_summaries_pipeline_run; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_summaries
    ADD CONSTRAINT fk_corpus_summaries_pipeline_run FOREIGN KEY (corpus_version_id, pipeline_run_id, run_kind) REFERENCES public.pipeline_runs(corpus_version_id, id, kind);


--
-- Name: corpus_versions fk_corpus_versions_ingestion_run; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_versions
    ADD CONSTRAINT fk_corpus_versions_ingestion_run FOREIGN KEY (id, pipeline_run_id, run_kind) REFERENCES public.pipeline_runs(corpus_version_id, id, kind);


--
-- Name: entity_aliases fk_entity_aliases_entity; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entity_aliases
    ADD CONSTRAINT fk_entity_aliases_entity FOREIGN KEY (graph_version_id, entity_id) REFERENCES public.entities(graph_version_id, id) ON DELETE CASCADE;


--
-- Name: entity_mentions fk_entity_mentions_entity; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entity_mentions
    ADD CONSTRAINT fk_entity_mentions_entity FOREIGN KEY (graph_version_id, entity_id) REFERENCES public.entities(graph_version_id, id) ON DELETE CASCADE;


--
-- Name: entity_mentions fk_entity_mentions_extraction; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entity_mentions
    ADD CONSTRAINT fk_entity_mentions_extraction FOREIGN KEY (graph_version_id, chunk_extraction_id, chunk_id) REFERENCES public.chunk_extractions(graph_version_id, id, chunk_id) ON DELETE CASCADE;


--
-- Name: graph_versions fk_graph_versions_corpus_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.graph_versions
    ADD CONSTRAINT fk_graph_versions_corpus_version FOREIGN KEY (book_id, corpus_version_id) REFERENCES public.corpus_versions(book_id, id);


--
-- Name: graph_versions fk_graph_versions_pipeline_run; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.graph_versions
    ADD CONSTRAINT fk_graph_versions_pipeline_run FOREIGN KEY (corpus_version_id, pipeline_run_id, run_kind) REFERENCES public.pipeline_runs(corpus_version_id, id, kind);


--
-- Name: llm_calls fk_llm_calls_pipeline_run; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.llm_calls
    ADD CONSTRAINT fk_llm_calls_pipeline_run FOREIGN KEY (corpus_version_id, pipeline_run_id) REFERENCES public.pipeline_runs(corpus_version_id, id);


--
-- Name: message_sources fk_message_sources_chat; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources
    ADD CONSTRAINT fk_message_sources_chat FOREIGN KEY (book_id, chat_id) REFERENCES public.chats(book_id, id) ON DELETE CASCADE;


--
-- Name: message_sources fk_message_sources_chunk; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources
    ADD CONSTRAINT fk_message_sources_chunk FOREIGN KEY (corpus_version_id, chunk_id) REFERENCES public.chunks(corpus_version_id, id);


--
-- Name: message_sources fk_message_sources_corpus_summary; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources
    ADD CONSTRAINT fk_message_sources_corpus_summary FOREIGN KEY (corpus_version_id, corpus_summary_id) REFERENCES public.corpus_summaries(corpus_version_id, id);


--
-- Name: message_sources fk_message_sources_graph_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources
    ADD CONSTRAINT fk_message_sources_graph_version FOREIGN KEY (book_id, graph_version_id, corpus_version_id) REFERENCES public.graph_versions(book_id, id, corpus_version_id);


--
-- Name: message_sources fk_message_sources_message; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources
    ADD CONSTRAINT fk_message_sources_message FOREIGN KEY (chat_id, message_id) REFERENCES public.messages(chat_id, id) ON DELETE CASCADE;


--
-- Name: message_sources fk_message_sources_relation; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.message_sources
    ADD CONSTRAINT fk_message_sources_relation FOREIGN KEY (graph_version_id, relation_id) REFERENCES public.relations(graph_version_id, id);


--
-- Name: narrative_backbones fk_narrative_backbones_graph_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_backbones
    ADD CONSTRAINT fk_narrative_backbones_graph_version FOREIGN KEY (book_id, graph_version_id, corpus_version_id) REFERENCES public.graph_versions(book_id, id, corpus_version_id);


--
-- Name: narrative_backbones fk_narrative_backbones_pipeline_run; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_backbones
    ADD CONSTRAINT fk_narrative_backbones_pipeline_run FOREIGN KEY (corpus_version_id, pipeline_run_id, run_kind) REFERENCES public.pipeline_runs(corpus_version_id, id, kind);


--
-- Name: narrative_branch_points fk_narrative_branch_points_backbone; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_branch_points
    ADD CONSTRAINT fk_narrative_branch_points_backbone FOREIGN KEY (narrative_backbone_id) REFERENCES public.narrative_backbones(id);


--
-- Name: narrative_branch_points fk_narrative_branch_points_event; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_branch_points
    ADD CONSTRAINT fk_narrative_branch_points_event FOREIGN KEY (narrative_event_id, narrative_backbone_id) REFERENCES public.narrative_events(id, narrative_backbone_id);


--
-- Name: narrative_branch_points fk_narrative_branch_points_llm_call; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_branch_points
    ADD CONSTRAINT fk_narrative_branch_points_llm_call FOREIGN KEY (llm_call_id) REFERENCES public.llm_calls(id);


--
-- Name: narrative_events fk_narrative_events_backbone; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_events
    ADD CONSTRAINT fk_narrative_events_backbone FOREIGN KEY (narrative_backbone_id, corpus_version_id) REFERENCES public.narrative_backbones(id, corpus_version_id);


--
-- Name: narrative_events fk_narrative_events_chapter; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_events
    ADD CONSTRAINT fk_narrative_events_chapter FOREIGN KEY (corpus_version_id, chapter_id) REFERENCES public.chapters(corpus_version_id, id);


--
-- Name: narrative_events fk_narrative_events_episode; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_events
    ADD CONSTRAINT fk_narrative_events_episode FOREIGN KEY (corpus_version_id, episode_chunk_id, episode_chunk_level) REFERENCES public.chunks(corpus_version_id, id, level);


--
-- Name: narrative_evidences fk_narrative_evidences_backbone; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_evidences
    ADD CONSTRAINT fk_narrative_evidences_backbone FOREIGN KEY (narrative_backbone_id, corpus_version_id) REFERENCES public.narrative_backbones(id, corpus_version_id);


--
-- Name: narrative_evidences fk_narrative_evidences_chunk; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_evidences
    ADD CONSTRAINT fk_narrative_evidences_chunk FOREIGN KEY (corpus_version_id, chunk_id, chunk_level) REFERENCES public.chunks(corpus_version_id, id, level);


--
-- Name: narrative_evidences fk_narrative_evidences_event; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_evidences
    ADD CONSTRAINT fk_narrative_evidences_event FOREIGN KEY (narrative_event_id, narrative_backbone_id) REFERENCES public.narrative_events(id, narrative_backbone_id);


--
-- Name: narrative_evidences fk_narrative_evidences_llm_call; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_evidences
    ADD CONSTRAINT fk_narrative_evidences_llm_call FOREIGN KEY (llm_call_id) REFERENCES public.llm_calls(id);


--
-- Name: narrative_participants fk_narrative_participants_backbone; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_participants
    ADD CONSTRAINT fk_narrative_participants_backbone FOREIGN KEY (narrative_backbone_id, graph_version_id) REFERENCES public.narrative_backbones(id, graph_version_id);


--
-- Name: narrative_participants fk_narrative_participants_entity; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_participants
    ADD CONSTRAINT fk_narrative_participants_entity FOREIGN KEY (graph_version_id, entity_id) REFERENCES public.entities(graph_version_id, id);


--
-- Name: narrative_participants fk_narrative_participants_event; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.narrative_participants
    ADD CONSTRAINT fk_narrative_participants_event FOREIGN KEY (narrative_event_id, narrative_backbone_id) REFERENCES public.narrative_events(id, narrative_backbone_id);


--
-- Name: pipeline_runs fk_pipeline_runs_corpus_version; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pipeline_runs
    ADD CONSTRAINT fk_pipeline_runs_corpus_version FOREIGN KEY (book_id, corpus_version_id) REFERENCES public.corpus_versions(book_id, id);


--
-- Name: exploration_events fk_rails_02ff026b01; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_02ff026b01 FOREIGN KEY (entity_id) REFERENCES public.entities(id);


--
-- Name: deletion_requests fk_rails_0aa4839f87; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.deletion_requests
    ADD CONSTRAINT fk_rails_0aa4839f87 FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: chapters fk_rails_0baf86d10d; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chapters
    ADD CONSTRAINT fk_rails_0baf86d10d FOREIGN KEY (corpus_version_id) REFERENCES public.corpus_versions(id) ON DELETE CASCADE;


--
-- Name: messages fk_rails_0f670de7ba; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT fk_rails_0f670de7ba FOREIGN KEY (chat_id) REFERENCES public.chats(id);


--
-- Name: answer_records fk_rails_1630492a2c; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_records
    ADD CONSTRAINT fk_rails_1630492a2c FOREIGN KEY (book_id) REFERENCES public.books(id);


--
-- Name: exploration_events fk_rails_1d987dbd43; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_1d987dbd43 FOREIGN KEY (message_id) REFERENCES public.messages(id) ON DELETE CASCADE;


--
-- Name: users_books fk_rails_1ddfed050e; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users_books
    ADD CONSTRAINT fk_rails_1ddfed050e FOREIGN KEY (book_id) REFERENCES public.books(id);


--
-- Name: artefacts fk_rails_30487b9e5c; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.artefacts
    ADD CONSTRAINT fk_rails_30487b9e5c FOREIGN KEY (chat_id) REFERENCES public.chats(id);


--
-- Name: solid_queue_recurring_executions fk_rails_318a5533ed; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_recurring_executions
    ADD CONSTRAINT fk_rails_318a5533ed FOREIGN KEY (job_id) REFERENCES public.solid_queue_jobs(id) ON DELETE CASCADE;


--
-- Name: deletion_requests fk_rails_39212387be; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.deletion_requests
    ADD CONSTRAINT fk_rails_39212387be FOREIGN KEY (book_id) REFERENCES public.books(id) ON DELETE SET NULL;


--
-- Name: solid_queue_failed_executions fk_rails_39bbc7a631; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_failed_executions
    ADD CONSTRAINT fk_rails_39bbc7a631 FOREIGN KEY (job_id) REFERENCES public.solid_queue_jobs(id) ON DELETE CASCADE;


--
-- Name: ai_spend_entries fk_rails_455f2533dc; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_spend_entries
    ADD CONSTRAINT fk_rails_455f2533dc FOREIGN KEY (ai_budget_id) REFERENCES public.ai_budgets(id);


--
-- Name: chapters fk_rails_4662d4a49d; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chapters
    ADD CONSTRAINT fk_rails_4662d4a49d FOREIGN KEY (parent_id) REFERENCES public.chapters(id) ON DELETE SET NULL;


--
-- Name: book_genres fk_rails_4a117802d7; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.book_genres
    ADD CONSTRAINT fk_rails_4a117802d7 FOREIGN KEY (book_id) REFERENCES public.books(id);


--
-- Name: solid_queue_blocked_executions fk_rails_4cd34e2228; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_blocked_executions
    ADD CONSTRAINT fk_rails_4cd34e2228 FOREIGN KEY (job_id) REFERENCES public.solid_queue_jobs(id) ON DELETE CASCADE;


--
-- Name: books fk_rails_53d51ce16a; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.books
    ADD CONSTRAINT fk_rails_53d51ce16a FOREIGN KEY (author_id) REFERENCES public.authors(id);


--
-- Name: exploration_events fk_rails_5dd4628128; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_5dd4628128 FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: answer_records fk_rails_5fe30fd54c; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_records
    ADD CONSTRAINT fk_rails_5fe30fd54c FOREIGN KEY (origin_message_id) REFERENCES public.messages(id) ON DELETE SET NULL;


--
-- Name: exploration_events fk_rails_630d47a120; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_630d47a120 FOREIGN KEY (graph_version_id) REFERENCES public.graph_versions(id);


--
-- Name: solid_queue_batch_executions fk_rails_7c5e073422; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_batch_executions
    ADD CONSTRAINT fk_rails_7c5e073422 FOREIGN KEY (batch_id) REFERENCES public.solid_queue_batches(id) ON DELETE CASCADE;


--
-- Name: deletion_requests fk_rails_80ab2ac3b7; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.deletion_requests
    ADD CONSTRAINT fk_rails_80ab2ac3b7 FOREIGN KEY (processed_by_id) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: solid_queue_ready_executions fk_rails_81fcbd66af; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_ready_executions
    ADD CONSTRAINT fk_rails_81fcbd66af FOREIGN KEY (job_id) REFERENCES public.solid_queue_jobs(id) ON DELETE CASCADE;


--
-- Name: exploration_events fk_rails_86e2d45f37; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_86e2d45f37 FOREIGN KEY (chat_id) REFERENCES public.chats(id) ON DELETE CASCADE;


--
-- Name: answer_record_uses fk_rails_950d68249d; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.answer_record_uses
    ADD CONSTRAINT fk_rails_950d68249d FOREIGN KEY (answer_record_id) REFERENCES public.answer_records(id) ON DELETE CASCADE;


--
-- Name: exploration_events fk_rails_97b0b8c89d; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_97b0b8c89d FOREIGN KEY (book_id) REFERENCES public.books(id);


--
-- Name: active_storage_variant_records fk_rails_993965df05; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_variant_records
    ADD CONSTRAINT fk_rails_993965df05 FOREIGN KEY (blob_id) REFERENCES public.active_storage_blobs(id);


--
-- Name: solid_queue_claimed_executions fk_rails_9cfe4d4944; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_claimed_executions
    ADD CONSTRAINT fk_rails_9cfe4d4944 FOREIGN KEY (job_id) REFERENCES public.solid_queue_jobs(id) ON DELETE CASCADE;


--
-- Name: relations fk_rails_9f6225ff64; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relations
    ADD CONSTRAINT fk_rails_9f6225ff64 FOREIGN KEY (predicate_id) REFERENCES public.predicates(id) ON DELETE RESTRICT;


--
-- Name: chats fk_rails_a08c2be551; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chats
    ADD CONSTRAINT fk_rails_a08c2be551 FOREIGN KEY (book_id) REFERENCES public.books(id);


--
-- Name: exploration_events fk_rails_a746f86154; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_a746f86154 FOREIGN KEY (relation_id) REFERENCES public.relations(id);


--
-- Name: book_genres fk_rails_ac5841e6a0; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.book_genres
    ADD CONSTRAINT fk_rails_ac5841e6a0 FOREIGN KEY (genre_id) REFERENCES public.genres(id);


--
-- Name: notifications fk_rails_b080fb4855; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT fk_rails_b080fb4855 FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: solid_queue_batch_executions fk_rails_bc9f981155; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_batch_executions
    ADD CONSTRAINT fk_rails_bc9f981155 FOREIGN KEY (job_id) REFERENCES public.solid_queue_jobs(id) ON DELETE CASCADE;


--
-- Name: corpus_versions fk_rails_c3412f73f9; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.corpus_versions
    ADD CONSTRAINT fk_rails_c3412f73f9 FOREIGN KEY (book_id) REFERENCES public.books(id);


--
-- Name: active_storage_attachments fk_rails_c3b3935057; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.active_storage_attachments
    ADD CONSTRAINT fk_rails_c3b3935057 FOREIGN KEY (blob_id) REFERENCES public.active_storage_blobs(id);


--
-- Name: solid_queue_scheduled_executions fk_rails_c4316f352d; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.solid_queue_scheduled_executions
    ADD CONSTRAINT fk_rails_c4316f352d FOREIGN KEY (job_id) REFERENCES public.solid_queue_jobs(id) ON DELETE CASCADE;


--
-- Name: users_books fk_rails_cd0488d50c; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users_books
    ADD CONSTRAINT fk_rails_cd0488d50c FOREIGN KEY (user_id) REFERENCES public.users(id);


--
-- Name: chats fk_rails_e555f43151; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.chats
    ADD CONSTRAINT fk_rails_e555f43151 FOREIGN KEY (user_id) REFERENCES public.users(id);


--
-- Name: exploration_events fk_rails_e8aa00cb92; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.exploration_events
    ADD CONSTRAINT fk_rails_e8aa00cb92 FOREIGN KEY (chunk_id) REFERENCES public.chunks(id);


--
-- Name: entities fk_rails_ee94ff3dc8; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.entities
    ADD CONSTRAINT fk_rails_ee94ff3dc8 FOREIGN KEY (graph_version_id) REFERENCES public.graph_versions(id);


--
-- Name: relation_evidences fk_relation_evidences_extraction; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relation_evidences
    ADD CONSTRAINT fk_relation_evidences_extraction FOREIGN KEY (graph_version_id, chunk_extraction_id, chunk_id) REFERENCES public.chunk_extractions(graph_version_id, id, chunk_id) ON DELETE CASCADE;


--
-- Name: relation_evidences fk_relation_evidences_relation; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relation_evidences
    ADD CONSTRAINT fk_relation_evidences_relation FOREIGN KEY (graph_version_id, relation_id) REFERENCES public.relations(graph_version_id, id) ON DELETE CASCADE;


--
-- Name: relations fk_relations_object; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relations
    ADD CONSTRAINT fk_relations_object FOREIGN KEY (graph_version_id, object_entity_id) REFERENCES public.entities(graph_version_id, id) ON DELETE CASCADE;


--
-- Name: relations fk_relations_subject; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.relations
    ADD CONSTRAINT fk_relations_subject FOREIGN KEY (graph_version_id, subject_entity_id) REFERENCES public.entities(graph_version_id, id) ON DELETE CASCADE;


--
-- PostgreSQL database dump complete
--

SET search_path TO "$user", public;

INSERT INTO "schema_migrations" (version) VALUES
('20261209120000'),
('20261208140000'),
('20261208100100'),
('20261208100000'),
('20261207124938'),
('20261207124928'),
('20261206083351'),
('20261205130000'),
('20261205120000'),
('20261204120000'),
('20261204100106'),
('20261203130424'),
('20261203130423'),
('20261203130422'),
('20261202200030'),
('20261202200029'),
('20261202200028'),
('20261202200027'),
('20261202200026'),
('20261202200024'),
('20261202200022'),
('20261202200021'),
('20261202200019'),
('20261202200018'),
('20261202200017'),
('20261202200016'),
('20261202200015'),
('20261202200014'),
('20261202200013'),
('20261202200012'),
('20261202200011'),
('20261202200010'),
('20261202200009'),
('20261202200008'),
('20261202200007'),
('20261202200006'),
('20261202200002'),
('20261202200001'),
('20261202170000'),
('20261202150000'),
('20261202104107'),
('20261201145030'),
('20261201141140'),
('20261201141134'),
('20261201111761'),
('20261201111760'),
('20261201111759'),
('20261201111758'),
('20261201111757'),
('20261201111756'),
('20261201105835'),
('20261201105834'),
('20261201105833'),
('20261130113901'),
('0');

