# Suppression définitive d'un livre (purge admin) — validée par le porteur du projet le 2026-12-05.
#
# Les gardes d'immutabilité (CreateImmutabilityGuards, puis corpus_summaries) interdisent, à juste titre,
# toute suppression d'un corpus scellé, d'un graphe finalisé, des runs, appels LLM et dépenses.
# Cette migration n'en retire aucune : elle ajoute UNE exception, la purge d'un livre, active uniquement
# dans la transaction qui exécute `SET LOCAL roman.allow_book_purge = 'on'` (Roman::BookPurge).
# Hors de cette transaction, les gardes se comportent exactement comme avant.
#
# Seul le DELETE est concerné (jamais INSERT ni UPDATE) : la ligne suivante est insérée en tête du corps
# de chaque garde.
#
#   IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF;
#
# Aucune table ni colonne n'est modifiée.
class AllowControlledBookPurge < ActiveRecord::Migration[8.1]
  GUARDS = %w[
    roman_guard_corpus_version roman_guard_corpus_child roman_guard_corpus_summary
    roman_guard_graph_version roman_guard_graph_child
    roman_guard_pipeline_run roman_guard_llm_call roman_guard_spend_entry
  ].freeze
  BYPASS = "  IF TG_OP = 'DELETE' AND roman_book_purge_active() THEN RETURN OLD; END IF; " \
           "-- purge admin d'un livre\n".freeze

  def up
    execute <<~SQL
      CREATE OR REPLACE FUNCTION roman_book_purge_active() RETURNS boolean LANGUAGE sql STABLE AS $$
        SELECT coalesce(current_setting('roman.allow_book_purge', true), '') = 'on'
      $$;
    SQL
    GUARDS.each do |name|
      definition = function_definition(name)
      raise "#{name} : exception de purge déjà présente" if definition.include?(BYPASS)

      patched = definition.sub(/^BEGIN\n/) { "BEGIN\n#{BYPASS}" }
      raise "#{name} : BEGIN introuvable" if patched == definition

      execute patched
    end
  end

  def down
    GUARDS.each do |name|
      definition = function_definition(name)
      execute definition.sub(BYPASS, "") if definition.include?(BYPASS)
    end
    execute "DROP FUNCTION IF EXISTS roman_book_purge_active()"
  end

  private

  def function_definition(name)
    select_value("SELECT pg_get_functiondef(#{quote("public.#{name}")}::regproc)")
  end
end
