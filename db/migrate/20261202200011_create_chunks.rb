# `chunks` : le texte d'une version de corpus découpé en trois niveaux imbriqués
# (macro ▸ méso ▸ micro). Seuls les micro-chunks portent un embedding (1536 dimensions,
# cohérent avec config/roman_ai.yml). search_vector est calculé par PostgreSQL (FTS français
# sans accents). Le modèle d'embedding est enregistré une fois, sur la version de corpus.
class CreateChunks < ActiveRecord::Migration[8.1]
  def change
    create_table :chunks do |t|
      t.bigint :corpus_version_id, null: false
      t.bigint :chapter_id                 # NULL pour les pages liminaires
      t.string :level, null: false         # macro | meso | micro
      t.bigint :parent_id                  # NULL seulement pour un macro
      t.string :parent_level               # copie technique du niveau du parent (contrôlée par FK)
      t.integer :position, null: false     # ordre de lecture au sein d'un niveau
      t.text :content, null: false
      t.integer :start_char, null: false   # positions dans corpus_versions.content
      t.integer :end_char, null: false
      t.integer :page_start
      t.integer :page_end
      t.integer :token_count
      t.vector :embedding, limit: 1536     # gem neighbor ; micro uniquement
      t.datetime :embedded_at
      t.virtual :search_vector, type: :tsvector,
                                as: "to_tsvector('public.french_unaccent'::regconfig, content)", stored: true
      t.timestamps

      t.index [:corpus_version_id, :id], unique: true
      t.index [:corpus_version_id, :id, :level], unique: true
      t.index [:corpus_version_id, :level, :position], unique: true
      t.index :parent_id
      t.index :chapter_id
      t.index :embedding, using: :hnsw, opclass: :vector_cosine_ops,
                          where: "embedding IS NOT NULL", name: "index_chunks_on_embedding_hnsw"
      t.index :search_vector, using: :gin, name: "index_chunks_on_search_vector"

      t.check_constraint "level IN ('macro', 'meso', 'micro')", name: "chunks_level_values"
      t.check_constraint <<~SQL.squish, name: "chunks_hierarchy"
           (level = 'macro' AND parent_id IS NULL     AND parent_level IS NULL)
        OR (level = 'meso'  AND parent_id IS NOT NULL AND parent_level = 'macro')
        OR (level = 'micro' AND parent_id IS NOT NULL AND parent_level = 'meso')
      SQL
      t.check_constraint "position >= 0", name: "chunks_position_positive"
      t.check_constraint "content <> ''", name: "chunks_content_present"
      t.check_constraint "start_char >= 0 AND end_char - start_char = char_length(content)", name: "chunks_offsets"
      t.check_constraint "(page_start IS NULL AND page_end IS NULL) OR (page_start >= 1 AND page_end >= page_start)",
                         name: "chunks_pages"
      t.check_constraint "token_count IS NULL OR token_count >= 0", name: "chunks_token_count"
      t.check_constraint "embedding IS NULL OR level = 'micro'", name: "chunks_embedding_micro_only"
      t.check_constraint "(embedding IS NULL) = (embedded_at IS NULL)", name: "chunks_embedding_timestamp"
    end

    add_foreign_key :chunks, :corpus_versions, column: :corpus_version_id, on_delete: :cascade,
                                               name: "fk_chunks_corpus_version"
    add_foreign_key :chunks, :chapters,
                    column: [:corpus_version_id, :chapter_id], primary_key: [:corpus_version_id, :id],
                    on_delete: :cascade, name: "fk_chunks_chapter"
    add_foreign_key :chunks, :chunks,
                    column: [:corpus_version_id, :parent_id, :parent_level],
                    primary_key: [:corpus_version_id, :id, :level],
                    on_delete: :cascade, name: "fk_chunks_parent"
  end
end
