# Étape 4.5 (option 2) : résumé de chaque chunk MACRO (épisode de quelques pages), niveau intermédiaire
# entre le passage méso et le chapitre. Le résumé macro référence son chunk (FK composite, même corpus).
class AddMacroLevelToCorpusSummaries < ActiveRecord::Migration[8.1]
  def up
    add_column :corpus_summaries, :chunk_id, :bigint
    add_column :corpus_summaries, :chunk_level, :string
    add_foreign_key :corpus_summaries, :chunks, column: %i[corpus_version_id chunk_id chunk_level],
                                                primary_key: %i[corpus_version_id id level],
                                                name: "fk_corpus_summaries_chunk"
    remove_index :corpus_summaries, name: "index_corpus_summaries_uniqueness"
    add_index :corpus_summaries, %i[corpus_version_id prompt_sha256 level chapter_id chunk_id], unique: true,
                                                                                                nulls_not_distinct: true,
                                                                                                name: "index_corpus_summaries_uniqueness"
    remove_check_constraint :corpus_summaries, name: "corpus_summaries_level_values"
    add_check_constraint :corpus_summaries, "level IN ('chapter', 'macro', 'book')", name: "corpus_summaries_level_values"
    remove_check_constraint :corpus_summaries, name: "corpus_summaries_chapter_iff_level"
    add_check_constraint :corpus_summaries, <<~SQL.squish, name: "corpus_summaries_target_by_level"
      (level = 'chapter' AND chapter_id IS NOT NULL AND chunk_id IS NULL)
      OR (level = 'macro' AND chunk_id IS NOT NULL AND chunk_level = 'macro')
      OR (level = 'book' AND chapter_id IS NULL AND chunk_id IS NULL)
    SQL
  end

  def down
    remove_check_constraint :corpus_summaries, name: "corpus_summaries_target_by_level"
    add_check_constraint :corpus_summaries, "(level = 'chapter') = (chapter_id IS NOT NULL)",
                         name: "corpus_summaries_chapter_iff_level"
    remove_check_constraint :corpus_summaries, name: "corpus_summaries_level_values"
    add_check_constraint :corpus_summaries, "level IN ('chapter', 'book')", name: "corpus_summaries_level_values"
    remove_index :corpus_summaries, name: "index_corpus_summaries_uniqueness"
    add_index :corpus_summaries, %i[corpus_version_id prompt_sha256 level chapter_id], unique: true,
                                                                                      nulls_not_distinct: true,
                                                                                      name: "index_corpus_summaries_uniqueness"
    remove_foreign_key :corpus_summaries, name: "fk_corpus_summaries_chunk"
    remove_column :corpus_summaries, :chunk_level
    remove_column :corpus_summaries, :chunk_id
  end
end
