# Étape 4.5 : résumés de la version de corpus (contexte large pour les questions globales).
#  - level 'chapter' : un résumé structuré par chapitre (événements ordonnés, lieux, transports, temps) ;
#  - level 'book'    : synopsis du livre, construit à partir des résumés de chapitres.
# Produits par un LLM APRÈS le scellement du corpus, par un run 'summarization' (traçabilité complète :
# llm_call, modèle, prompt). Insertion seule : un résumé n'est jamais modifié ni supprimé ; un nouveau
# prompt produit de nouvelles lignes (prompt_sha256 différent).
class CreateCorpusSummaries < ActiveRecord::Migration[8.1]
  PIPELINE_PURPOSES = %w[embedding kg_extraction kg_consolidation evaluation_judge summary].freeze
  CONVERSATION_PURPOSES = %w[rerank chat_answer query_embedding].freeze

  def up
    replace_check :pipeline_runs, "pipeline_runs_kind_values", "kind IN ('ingestion', 'graph_build', 'summarization')"
    replace_check :llm_calls, "llm_calls_purpose_values",
                  "purpose IN ('embedding', 'kg_extraction', 'kg_consolidation', 'summary')"
    replace_check :ai_spend_entries, "ase_purpose_values",
                  "purpose IN (#{list(PIPELINE_PURPOSES + CONVERSATION_PURPOSES)})"
    replace_check :ai_spend_entries, "ase_scope_purpose", <<~SQL.squish
      (scope = 'pipeline' AND purpose IN (#{list(PIPELINE_PURPOSES)}) AND pipeline_run_id IS NOT NULL)
      OR (scope = 'conversation' AND purpose IN (#{list(CONVERSATION_PURPOSES)}) AND chat_id IS NOT NULL)
    SQL

    create_table :corpus_summaries do |t|
      t.bigint :corpus_version_id, null: false
      t.bigint :pipeline_run_id, null: false
      t.string :run_kind, null: false, default: "summarization"
      t.string :level, null: false
      t.bigint :chapter_id
      t.integer :position, null: false # ordre du récit (position du chapitre ; 0 pour le livre)
      t.text :content, null: false     # résumé rédigé (texte injecté dans le contexte du chatbot)
      t.jsonb :structured, null: false, default: {} # événements ordonnés, lieux, personnages, transports, repères de temps
      t.vector :embedding, limit: 1536 # vecteur du résumé (canal « résumés » de la recherche)
      t.string :model, null: false
      t.string :prompt_version, null: false
      t.string :prompt_sha256, null: false
      t.bigint :llm_call_id
      t.timestamps

      t.index %i[corpus_version_id prompt_sha256 level chapter_id], unique: true, nulls_not_distinct: true,
                                                                    name: "index_corpus_summaries_uniqueness"
      t.index %i[corpus_version_id level position]
      t.check_constraint "level IN ('chapter', 'book')", name: "corpus_summaries_level_values"
      t.check_constraint "(level = 'chapter') = (chapter_id IS NOT NULL)", name: "corpus_summaries_chapter_iff_level"
      t.check_constraint "run_kind = 'summarization'", name: "corpus_summaries_run_kind"
      t.check_constraint "prompt_sha256 ~ '^[0-9a-f]{64}$'", name: "corpus_summaries_prompt_sha256_format"
      t.check_constraint "length(content) > 0", name: "corpus_summaries_content_present"
    end
    add_foreign_key :corpus_summaries, :corpus_versions, name: "fk_corpus_summaries_corpus_version"
    add_foreign_key :corpus_summaries, :pipeline_runs, column: %i[corpus_version_id pipeline_run_id run_kind],
                                                       primary_key: %i[corpus_version_id id kind],
                                                       name: "fk_corpus_summaries_pipeline_run"
    add_foreign_key :corpus_summaries, :chapters, column: %i[corpus_version_id chapter_id],
                                                  primary_key: %i[corpus_version_id id],
                                                  name: "fk_corpus_summaries_chapter"
    add_foreign_key :corpus_summaries, :llm_calls, name: "fk_corpus_summaries_llm_call"

    execute <<~SQL
      CREATE FUNCTION roman_guard_corpus_summary() RETURNS trigger LANGUAGE plpgsql AS $$
      DECLARE
        v_status text;
      BEGIN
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
      CREATE TRIGGER corpus_summaries_guard BEFORE INSERT OR UPDATE OR DELETE ON corpus_summaries
        FOR EACH ROW EXECUTE FUNCTION roman_guard_corpus_summary();
      ALTER TABLE corpus_summaries ENABLE ALWAYS TRIGGER corpus_summaries_guard;
      CREATE TRIGGER corpus_summaries_no_truncate BEFORE TRUNCATE ON corpus_summaries
        FOR EACH STATEMENT EXECUTE FUNCTION roman_forbid_truncate();
      ALTER TABLE corpus_summaries ENABLE ALWAYS TRIGGER corpus_summaries_no_truncate;
    SQL
  end

  def down
    execute "DROP TABLE corpus_summaries; DROP FUNCTION roman_guard_corpus_summary();"
    replace_check :pipeline_runs, "pipeline_runs_kind_values", "kind IN ('ingestion', 'graph_build')"
    replace_check :llm_calls, "llm_calls_purpose_values",
                  "purpose IN ('embedding', 'kg_extraction', 'kg_consolidation')"
    pipeline = PIPELINE_PURPOSES - ["summary"]
    replace_check :ai_spend_entries, "ase_purpose_values", "purpose IN (#{list(pipeline + CONVERSATION_PURPOSES)})"
    replace_check :ai_spend_entries, "ase_scope_purpose", <<~SQL.squish
      (scope = 'pipeline' AND purpose IN (#{list(pipeline)}) AND pipeline_run_id IS NOT NULL)
      OR (scope = 'conversation' AND purpose IN (#{list(CONVERSATION_PURPOSES)}) AND chat_id IS NOT NULL)
    SQL
  end

  private

  def list(values) = values.map { |v| "'#{v}'" }.join(", ")

  def replace_check(table, name, expression)
    remove_check_constraint table, name: name
    add_check_constraint table, expression, name: name
  end
end
