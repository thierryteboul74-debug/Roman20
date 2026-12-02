# Contrôle d'intégrité des gardes PostgreSQL (risque R3) : chaque table protégée doit avoir ses
# deux triggers, en mode ENABLE ALWAYS ('A'). Un trigger désactivé ou supprimé est signalé.
module Roman
  module Integrity
    PROTECTED_TABLES = RomanGuards::TABLES # défini dans config/initializers/roman_guard_protection.rb

    module_function

    # Retourne la liste des anomalies (vide si tout est conforme).
    def problems(connection = ActiveRecord::Base.connection)
      rows = connection.select_rows(<<~SQL).to_h { |name, state| [name, state] }
        SELECT tgname, tgenabled FROM pg_trigger WHERE NOT tgisinternal AND tgname LIKE '%\\_guard' OR tgname LIKE '%\\_no\\_truncate'
      SQL
      PROTECTED_TABLES.flat_map do |table|
        %W[#{table}_guard #{table}_no_truncate].filter_map do |trigger|
          state = rows[trigger]
          if state.nil? then "#{trigger} : absent"
          elsif state != "A" then "#{trigger} : état #{state} (attendu A = ENABLE ALWAYS)"
          end
        end
      end
    end
  end
end
