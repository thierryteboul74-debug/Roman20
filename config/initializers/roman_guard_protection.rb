# Protège les triggers d'immutabilité Roman 2.0 contre deux mécanismes INTERNES de Rails
# (constatés en test, étape 4.3) :
#  1. disable_referential_integrity (chargement des fixtures) exécute `ENABLE TRIGGER ALL` à la
#     sortie, ce qui rétrograde nos triggers ENABLE ALWAYS ('A') en ENABLE ('O').
#     -> on les remet systématiquement en ENABLE ALWAYS.
#  2. truncate_tables (db:truncate_all, db:seed:replant) désactive TOUS les triggers, y compris
#     ENABLE ALWAYS, et viderait les tables gelées.
#     -> on refuse de tronquer une table protégée, SAUF en environnement de test : Rails vide les
#        bases des workers parallèles par truncate_tables au début de chaque exécution (base jetable).
module RomanGuards
  TABLES = %w[corpus_versions chapters chunks graph_versions chunk_extractions entities entity_aliases
              entity_mentions relations relation_evidences pipeline_runs llm_calls ai_budgets ai_spend_entries
              corpus_summaries exploration_events answer_records narrative_backbones character_profiles
              narrative_events narrative_participants narrative_evidences narrative_branch_points].freeze

  module AdapterExtension
    def disable_referential_integrity(&)
      super
    ensure
      restore_roman_guard_triggers
    end

    def truncate_tables(*table_names)
      guarded = table_names.map(&:to_s) & RomanGuards::TABLES
      if guarded.any? && !Rails.env.test?
        raise ActiveRecord::ActiveRecordError,
              "Roman 2.0 : TRUNCATE refusé sur des tables protégées (#{guarded.join(', ')}). " \
              "Ces données sont immuables ; recréez la base (db:drop db:create db:migrate) si nécessaire."
      end
      super
    end

    private

    def restore_roman_guard_triggers
      existing = select_values(<<~SQL)
        SELECT tgname FROM pg_trigger WHERE NOT tgisinternal AND (tgname LIKE '%\\_guard' OR tgname LIKE '%\\_no\\_truncate')
      SQL
      statements = RomanGuards::TABLES.flat_map do |table|
        %W[#{table}_guard #{table}_no_truncate].select { |t| existing.include?(t) }.map do |trigger|
          "ALTER TABLE #{quote_table_name(table)} ENABLE ALWAYS TRIGGER #{trigger}"
        end
      end
      execute(statements.join(";")) if statements.any?
    end
  end
end

ActiveSupport.on_load(:active_record_postgresqladapter) do
  prepend RomanGuards::AdapterExtension
end
