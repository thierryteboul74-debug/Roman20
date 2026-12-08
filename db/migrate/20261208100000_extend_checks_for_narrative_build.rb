# Narrative Backbone, phase WI-1a (docs/NARRATIVE_BACKBONE_PHASE0.md, § 6.3) — validée par le porteur du projet
# le 2026-12-08. Le pipeline narratif réutilise l'infrastructure existante (runs, llm_calls, budget) : on élargit
# seulement les listes de valeurs autorisées.
#  - pipeline_runs.kind      += narrative_build (avec modèle et prompt obligatoires, comme graph_build) ;
#  - llm_calls.purpose       += character_profile, narrative_extraction, narrative_verification ;
#  - ai_spend_entries.purpose : mêmes ajouts, dans le scope « pipeline ».
# Le scope « what_if » (dépenses d'un scénario) viendra avec les tables what_if_* (phase WI-5).
class ExtendChecksForNarrativeBuild < ActiveRecord::Migration[8.1]
  RUN_KINDS = %w[ingestion graph_build summarization].freeze
  LLM_PURPOSES = %w[embedding kg_extraction kg_consolidation summary].freeze
  PIPELINE_PURPOSES = %w[embedding kg_extraction kg_consolidation evaluation_judge summary].freeze
  CONVERSATION_PURPOSES = %w[rerank chat_answer query_embedding cache_check].freeze
  NARRATIVE_PURPOSES = %w[character_profile narrative_extraction narrative_verification].freeze

  def up
    replace_checks(RUN_KINDS + %w[narrative_build], LLM_PURPOSES + NARRATIVE_PURPOSES,
                   PIPELINE_PURPOSES + NARRATIVE_PURPOSES)
    add_check_constraint :pipeline_runs,
                         "kind <> 'narrative_build' OR (generation_model IS NOT NULL AND prompt_version IS NOT NULL " \
                         "AND prompt_sha256 IS NOT NULL)",
                         name: "pipeline_runs_narrative_build_has_prompt"
  end

  def down
    remove_check_constraint :pipeline_runs, name: "pipeline_runs_narrative_build_has_prompt"
    replace_checks(RUN_KINDS, LLM_PURPOSES, PIPELINE_PURPOSES)
  end

  private

  def replace_checks(run_kinds, llm_purposes, pipeline_purposes)
    replace_check :pipeline_runs, "pipeline_runs_kind_values", "kind IN (#{list(run_kinds)})"
    replace_check :llm_calls, "llm_calls_purpose_values", "purpose IN (#{list(llm_purposes)})"
    replace_check :ai_spend_entries, "ase_purpose_values",
                  "purpose IN (#{list(pipeline_purposes + CONVERSATION_PURPOSES)})"
    replace_check :ai_spend_entries, "ase_scope_purpose", <<~SQL.squish
      (scope = 'pipeline' AND purpose IN (#{list(pipeline_purposes)}) AND pipeline_run_id IS NOT NULL)
      OR (scope = 'conversation' AND purpose IN (#{list(CONVERSATION_PURPOSES)}) AND chat_id IS NOT NULL)
    SQL
  end

  def list(values) = values.map { |v| "'#{v}'" }.join(", ")

  def replace_check(table, name, expression)
    remove_check_constraint table, name: name
    add_check_constraint table, expression, name: name
  end
end
