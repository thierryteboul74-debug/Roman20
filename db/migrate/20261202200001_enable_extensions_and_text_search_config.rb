# Extensions PostgreSQL et configuration de recherche plein texte.
#  - vector   : embeddings (pgvector), index HNSW
#  - unaccent : recherche insensible aux accents
#  - french_unaccent : configuration FTS = racinisation française + suppression des accents.
#    Utilisée par la colonne générée chunks.search_vector (une colonne générée exige une
#    expression immuable : unaccent() ne l'est pas, une configuration FTS l'est).
class EnableExtensionsAndTextSearchConfig < ActiveRecord::Migration[8.1]
  REQUIRED = %w[vector unaccent].freeze

  def up
    REQUIRED.each do |name|
      next if select_value("SELECT 1 FROM pg_available_extensions WHERE name = #{quote(name)}")

      raise ActiveRecord::MigrationError,
            "L'extension PostgreSQL « #{name} » n'est pas installée sur ce serveur. Voir PGVECTOR_SETUP.md."
    end

    enable_extension "vector"
    enable_extension "unaccent"

    execute <<~SQL
      CREATE TEXT SEARCH CONFIGURATION public.french_unaccent (COPY = pg_catalog.french);
      ALTER TEXT SEARCH CONFIGURATION public.french_unaccent
        ALTER MAPPING FOR hword, hword_part, word WITH public.unaccent, french_stem;
    SQL
  end

  def down
    execute "DROP TEXT SEARCH CONFIGURATION IF EXISTS public.french_unaccent"
    disable_extension "unaccent"
    disable_extension "vector"
  end
end
