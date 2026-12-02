# Roman 2.0 : `message_sources`, sources réellement utilisées pour construire une réponse RAG + GraphRAG
# (passage = chunk, fait du graphe = relation, résumé = corpus_summary). Utilisée d'abord par la page sandpit.
# Regroupe, pour le dépôt de l'équipe, les migrations 020 et 025 du clone de développement.
#
# Garanties en base :
#  - le graphe interrogé appartient au livre de la conversation ;
#  - le chunk / le résumé cité appartient au corpus de ce graphe, la relation citée à ce graphe ;
#  - une source citée est indestructible (FK sans ON DELETE vers graphes, chunks, relations, résumés) ;
#  - supprimer une conversation ou un message supprime ses sources (ON DELETE CASCADE).
#
# Tables de l'équipe : seuls deux index uniques sont AJOUTÉS (cibles des clés étrangères composites) ;
# aucune colonne de `chats` ou de `messages` n'est créée ni modifiée.
class CreateMessageSourcesForRag < ActiveRecord::Migration[8.1]
  def change
    add_index :chats, %i[book_id id], unique: true, name: "index_chats_on_book_id_and_id"
    add_index :messages, %i[chat_id id], unique: true, name: "index_messages_on_chat_id_and_id"
    add_index :corpus_summaries, %i[corpus_version_id id], unique: true

    create_table :message_sources do |t|
      t.bigint :book_id, null: false
      t.bigint :chat_id, null: false
      t.bigint :message_id, null: false
      t.bigint :graph_version_id, null: false
      t.bigint :corpus_version_id, null: false
      t.string :source_type, null: false   # chunk | relation | summary
      t.bigint :chunk_id
      t.bigint :relation_id
      t.bigint :corpus_summary_id
      t.integer :rank, null: false         # 1 = la plus pertinente
      t.float :distance                    # distance cosinus (sources chunk)
      t.float :rrf_score
      t.float :rerank_score
      t.float :final_score
      t.jsonb :channels, null: false, default: {} # canaux de recherche, profil, libellé [S1]/[F2]…
      t.timestamps

      t.index %i[message_id rank], unique: true
      t.index %i[message_id chunk_id], unique: true, where: "chunk_id IS NOT NULL",
                                       name: "index_message_sources_on_message_and_chunk"
      t.index %i[message_id relation_id], unique: true, where: "relation_id IS NOT NULL",
                                          name: "index_message_sources_on_message_and_relation"
      t.index %i[message_id corpus_summary_id], unique: true, where: "corpus_summary_id IS NOT NULL",
                                                name: "index_message_sources_on_message_and_summary"
      t.index :chunk_id
      t.index :relation_id
      t.index :graph_version_id
      t.index %i[book_id chat_id]

      t.check_constraint <<~SQL.squish, name: "message_sources_one_target"
        (source_type = 'chunk' AND chunk_id IS NOT NULL AND relation_id IS NULL AND corpus_summary_id IS NULL)
        OR (source_type = 'relation' AND relation_id IS NOT NULL AND chunk_id IS NULL AND corpus_summary_id IS NULL)
        OR (source_type = 'summary' AND corpus_summary_id IS NOT NULL AND chunk_id IS NULL AND relation_id IS NULL)
      SQL
      t.check_constraint "rank >= 1", name: "message_sources_rank_positive"
      t.check_constraint "distance IS NULL OR (distance >= 0 AND distance <= 2)", name: "message_sources_distance_range"
    end

    add_foreign_key :message_sources, :messages, column: %i[chat_id message_id], primary_key: %i[chat_id id],
                                                 on_delete: :cascade, name: "fk_message_sources_message"
    add_foreign_key :message_sources, :chats, column: %i[book_id chat_id], primary_key: %i[book_id id],
                                              on_delete: :cascade, name: "fk_message_sources_chat"
    add_foreign_key :message_sources, :graph_versions, column: %i[book_id graph_version_id corpus_version_id],
                                                       primary_key: %i[book_id id corpus_version_id],
                                                       name: "fk_message_sources_graph_version"
    add_foreign_key :message_sources, :chunks, column: %i[corpus_version_id chunk_id],
                                               primary_key: %i[corpus_version_id id], name: "fk_message_sources_chunk"
    add_foreign_key :message_sources, :relations, column: %i[graph_version_id relation_id],
                                                  primary_key: %i[graph_version_id id], name: "fk_message_sources_relation"
    add_foreign_key :message_sources, :corpus_summaries, column: %i[corpus_version_id corpus_summary_id],
                                                         primary_key: %i[corpus_version_id id],
                                                         name: "fk_message_sources_corpus_summary"
  end
end
