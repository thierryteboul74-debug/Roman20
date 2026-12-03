# Roman 2.0, étape 5.3 : réponses du chatbot CONSERVÉES et PARTAGÉES entre lecteurs (cache sémantique).
#
# answer_records : trace complète d'une réponse calculée (question, embedding, analyse, contexte envoyé,
#   sources, réponse, tokens, coût, durée). La clé du cache est (graphe, empreinte du prompt de réponse,
#   portée de lecture) ; une question équivalente sur le même graphe réutilise la réponse sans la repayer.
#   Aucun identifiant de lecteur : seul un lien technique vers le message d'origine (mis à vide s'il est supprimé).
#   Contenu figé (trigger answer_records_guard, ENABLE ALWAYS) : seuls les compteurs (réutilisations, avis),
#   `revoked_at` (retrait du partage) et la mise à vide du message d'origine restent modifiables.
#
# answer_record_uses : chaque message assistant qui provient d'un enregistrement, calculé ou réutilisé
#   (niveau de correspondance, similarité, contrôle IA), et l'avis 👍 / 👎 du lecteur sur CE message.
#   Aucune colonne n'est ajoutée à la table `messages` de l'équipe.
#
# Le contrôle d'équivalence par IA (niveau N3) est un nouvel usage du budget : `cache_check` (scope conversation).
class CreateAnswerRecords < ActiveRecord::Migration[8.1]
  PIPELINE_PURPOSES = %w[embedding kg_extraction kg_consolidation evaluation_judge summary].freeze
  OLD_CONVERSATION_PURPOSES = %w[rerank chat_answer query_embedding].freeze
  CONVERSATION_PURPOSES = (OLD_CONVERSATION_PURPOSES + %w[cache_check]).freeze
  MUTABLE_COLUMNS = %w[reuse_count feedback_up feedback_down revoked_at updated_at origin_message_id].freeze

  def up
    replace_purposes(CONVERSATION_PURPOSES)

    create_table :answer_records do |t|
      t.references :book, null: false, foreign_key: true, index: false
      t.bigint :graph_version_id, null: false
      t.bigint :corpus_version_id, null: false
      t.text :question, null: false                  # jamais montré aux autres lecteurs
      t.text :question_normalized, null: false       # minuscules, sans accents ni ponctuation (N1)
      t.string :question_sha256, null: false
      t.vector :question_embedding, limit: 1536      # N2 : voisins pgvector (cosinus)
      t.string :intent
      t.string :scope
      t.string :keywords, array: true, null: false, default: []
      t.integer :reading_limit_chapter               # futur anti-spoiler ; NULL = tout le livre
      t.string :answer_prompt_sha256, null: false    # modèle + consignes + profils de contexte
      t.string :model, null: false
      t.string :profile
      t.jsonb :payload, null: false, default: {}     # contexte réellement envoyé, tel que l'API le restitue
      t.jsonb :sources, null: false, default: []     # message_sources à recopier lors d'une réutilisation
      t.text :answer, null: false
      t.integer :input_tokens
      t.integer :output_tokens
      t.integer :duration_ms
      t.decimal :cost_usd, precision: 12, scale: 6, null: false, default: 0
      t.boolean :shareable, null: false, default: false
      t.references :origin_message, foreign_key: { to_table: :messages, on_delete: :nullify }
      t.integer :reuse_count, null: false, default: 0
      t.integer :feedback_up, null: false, default: 0
      t.integer :feedback_down, null: false, default: 0
      t.datetime :revoked_at
      t.timestamps

      t.index %i[graph_version_id answer_prompt_sha256 question_sha256], name: "index_answer_records_exact"
      t.index :book_id
      t.check_constraint "question_sha256 ~ '^[0-9a-f]{64}$'", name: "answer_records_question_sha256_format"
      t.check_constraint "answer_prompt_sha256 ~ '^[0-9a-f]{64}$'", name: "answer_records_prompt_sha256_format"
      t.check_constraint "length(answer) > 0", name: "answer_records_answer_present"
      t.check_constraint "reuse_count >= 0 AND feedback_up >= 0 AND feedback_down >= 0",
                         name: "answer_records_counters_positive"
    end
    add_index :answer_records, :question_embedding, using: :hnsw, opclass: :vector_cosine_ops,
                                                    name: "index_answer_records_on_question_embedding"
    add_foreign_key :answer_records, :graph_versions, column: %i[book_id graph_version_id corpus_version_id],
                                                      primary_key: %i[book_id id corpus_version_id],
                                                      name: "fk_answer_records_graph_version"

    create_table :answer_record_uses do |t|
      t.references :answer_record, null: false, foreign_key: { on_delete: :cascade }
      t.bigint :chat_id, null: false
      t.bigint :message_id, null: false
      t.string :kind, null: false                    # computed | reused
      t.string :match_level                          # exact | similar (réutilisation)
      t.float :similarity                            # similarité cosinus des questions (N2)
      t.boolean :verified_by_llm, null: false, default: false
      t.integer :feedback                            # 1 = 👍, -1 = 👎, NULL = pas d'avis
      t.timestamps

      t.index :message_id, unique: true
      t.index :chat_id
      t.check_constraint "kind IN ('computed', 'reused')", name: "answer_record_uses_kind_values"
      t.check_constraint "(kind = 'reused') = (match_level IS NOT NULL)", name: "answer_record_uses_level_iff_reused"
      t.check_constraint "match_level IS NULL OR match_level IN ('exact', 'similar')",
                         name: "answer_record_uses_level_values"
      t.check_constraint "feedback IS NULL OR feedback IN (-1, 1)", name: "answer_record_uses_feedback_values"
    end
    add_foreign_key :answer_record_uses, :messages, column: %i[chat_id message_id], primary_key: %i[chat_id id],
                                                    on_delete: :cascade, name: "fk_answer_record_uses_message"

    execute <<~SQL
      CREATE FUNCTION roman_guard_answer_record() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
        IF TG_OP = 'UPDATE' AND
           (to_jsonb(NEW) - ARRAY[#{MUTABLE_COLUMNS.map { |c| "'#{c}'" }.join(', ')}])
             IS DISTINCT FROM (to_jsonb(OLD) - ARRAY[#{MUTABLE_COLUMNS.map { |c| "'#{c}'" }.join(', ')}]) THEN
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
      CREATE TRIGGER answer_records_guard BEFORE INSERT OR UPDATE OR DELETE ON answer_records
        FOR EACH ROW EXECUTE FUNCTION roman_guard_answer_record();
      ALTER TABLE answer_records ENABLE ALWAYS TRIGGER answer_records_guard;
      CREATE TRIGGER answer_records_no_truncate BEFORE TRUNCATE ON answer_records
        FOR EACH STATEMENT EXECUTE FUNCTION roman_forbid_truncate();
      ALTER TABLE answer_records ENABLE ALWAYS TRIGGER answer_records_no_truncate;
    SQL
  end

  def down
    drop_table :answer_record_uses
    drop_table :answer_records
    execute "DROP FUNCTION roman_guard_answer_record()"
    replace_purposes(OLD_CONVERSATION_PURPOSES)
  end

  private

  def replace_purposes(conversation)
    replace_check :ai_spend_entries, "ase_purpose_values", "purpose IN (#{list(PIPELINE_PURPOSES + conversation)})"
    replace_check :ai_spend_entries, "ase_scope_purpose", <<~SQL.squish
      (scope = 'pipeline' AND purpose IN (#{list(PIPELINE_PURPOSES)}) AND pipeline_run_id IS NOT NULL)
      OR (scope = 'conversation' AND purpose IN (#{list(conversation)}) AND chat_id IS NOT NULL)
    SQL
  end

  def list(values) = values.map { |v| "'#{v}'" }.join(", ")

  def replace_check(table, name, expression)
    remove_check_constraint table, name: name
    add_check_constraint table, expression, name: name
  end
end
