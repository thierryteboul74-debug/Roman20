# Import d'un livre exporté par Roman::Transfer::Exporter, SANS aucun appel IA.
#   Roman::Transfer::Importer.call(path: "…roman.json.gz", book: book, activate: :auto)
#
# Les gardes PostgreSQL (triggers d'immutabilité) restent actives : l'import rejoue le cycle de vie normal.
#   corpus importing -> chunking (chapitres, chunks) -> embedding -> sealed ;
#   runs running -> état final ; llm_calls in_flight -> état final ;
#   résumés (corpus scellé) ; graphe building (extractions, entités, relations…) -> consolidating -> finalized.
# Les identifiants sont renumérotés ; les prédicats sont retrouvés par leur code.
# Tout se fait dans UNE transaction : en cas d'erreur, rien n'est importé.
module Roman
  module Transfer
    class Importer
      # Colonnes de cycle de vie : posées à l'état initial à l'insertion, puis à l'état final par transition.
      CALL_RESULT = %w[status response response_sha256 finish_reason http_status input_tokens output_tokens
                       cache_read_tokens duration_ms cost_usd error_message updated_at].freeze
      RUN_RESULT = %w[status finished_at error_message pause_reason paused_at updated_at].freeze

      def self.call(path:, book:, activate: :auto, log: ->(_msg) {})
        new(path, book, activate, log).call
      end

      def initialize(path, book, activate, log)
        @data = JSON.parse(Zlib::GzipReader.open(path.to_s, &:read))
        @book = book
        @activate = activate
        @log = log
        @ids = Hash.new { |hash, key| hash[key] = {} } # table -> { ancien id -> nouvel id }
      end

      def call
        check!
        graph = ActiveRecord::Base.transaction do
          import_corpus!
          import_summaries!
          import_graph!
        end
        activate!(graph)
        stats(graph.reload)
      end

      private

      def table(name) = @data.fetch("tables").fetch(name)
      def map(table, old_id) = old_id && @ids[table].fetch(old_id)
      def runs = (@runs ||= table("pipeline_runs").index_by { |r| r["id"] })

      # ---------- Contrôles préalables (aucune écriture) ----------
      def check!
        unless @data["format"] == FORMAT && @data["format_version"] == FORMAT_VERSION
          raise Error, "fichier non reconnu (format #{@data['format']} v#{@data['format_version']})"
        end

        { CorpusVersion => "corpus_versions", PipelineRun => "pipeline_runs", LlmCall => "llm_calls",
          Chapter => "chapters", Chunk => "chunks", CorpusSummary => "corpus_summaries",
          GraphVersion => "graph_versions", ChunkExtraction => "chunk_extractions", Entity => "entities",
          EntityAlias => "entity_aliases", EntityMention => "entity_mentions", Relation => "relations",
          RelationEvidence => "relation_evidences" }.each do |model, name|
          unknown = (table(name).first&.keys.to_a - ["predicate_code"]) - Transfer.stored_columns(model)
          raise Error, "colonnes inconnues dans #{name} : #{unknown.join(', ')} (schéma différent)" if unknown.any?
        end

        missing = @data["predicates"].map { |p| p["code"] } - Predicate.pluck(:code)
        raise Error, "prédicats absents : #{missing.join(', ')} (lancer bin/rails db:seed)" if missing.any?

        # Déjà importé = ce PDF a déjà un graphe finalisé dans ce livre. Un corpus du même PDF dont le graphe
        # n'a jamais abouti (traitement interrompu) ne bloque pas : l'import ajoute une version complète.
        sha = table("corpus_versions").first["source_sha256"]
        same_pdf = @book.corpus_versions.where(source_sha256: sha).where.not(status: "failed")
        return unless GraphVersion.where(corpus_version_id: same_pdf.select(:id), status: "finalized").exists?

        raise Error, "ce PDF est déjà importé pour « #{@book.title} » (même SHA-256) : rien à faire"
      end

      # ---------- Corpus ----------
      def import_corpus!
        source = table("corpus_versions").first
        corpus_id = insert(CorpusVersion, source.except("id", "pipeline_run_id", "sealed_at", "embedding_provider",
                                                        "embedding_model", "embedding_dimensions", "error_message")
                                                .merge("book_id" => @book.id, "status" => "importing",
                                                       "version" => CorpusVersion.next_version_for(@book)))
        @ids["corpus_versions"][source["id"]] = corpus_id
        @corpus_id = corpus_id
        ingestion = runs.fetch(source["pipeline_run_id"])
        open_run(ingestion)
        update(CorpusVersion, corpus_id, "pipeline_run_id" => map("pipeline_runs", ingestion["id"]), "status" => "chunking")

        table("chapters").sort_by { |row| row["position"].to_i }.each do |row|
          @ids["chapters"][row["id"]] = insert(Chapter, row.except("id").merge(
            "corpus_version_id" => corpus_id,
            "parent_id" => map("chapters", row["parent_id"])
          ))
        end
        table("chunks").each do |row|
          @ids["chunks"][row["id"]] = insert(Chunk, row.except("id").merge(
            "corpus_version_id" => corpus_id, "chapter_id" => map("chapters", row["chapter_id"]),
            "parent_id" => map("chunks", row["parent_id"])
          ))
        end
        update(CorpusVersion, corpus_id, "status" => "embedding")
        import_calls(ingestion)
        update(CorpusVersion, corpus_id, source.slice("status", "sealed_at", "embedding_provider", "embedding_model",
                                                      "embedding_dimensions", "error_message", "updated_at"))
        close_run(ingestion)
        @log.call("Corpus : #{table('chapters').size} chapitres, #{table('chunks').size} chunks")
      end

      # ---------- Résumés ----------
      def import_summaries!
        table("corpus_summaries").group_by { |s| s["pipeline_run_id"] }.each do |run_id, summaries|
          run = runs.fetch(run_id)
          open_run(run)
          import_calls(run)
          summaries.each do |row|
            insert(CorpusSummary, row.except("id").merge(
              "corpus_version_id" => @corpus_id, "pipeline_run_id" => map("pipeline_runs", run_id),
              "chapter_id" => map("chapters", row["chapter_id"]), "chunk_id" => map("chunks", row["chunk_id"]),
              "llm_call_id" => map("llm_calls", row["llm_call_id"])
            ))
          end
          close_run(run)
        end
        @log.call("Résumés : #{table('corpus_summaries').size}")
      end

      # ---------- Graphe ----------
      def import_graph!
        source = table("graph_versions").first
        run = runs.fetch(source["pipeline_run_id"])
        open_run(run)
        graph_id = insert(GraphVersion, source.except("id", "activated_at", "deactivated_at", "finalized_at",
                                                      "error_message", "consolidation_model")
                                              .merge("book_id" => @book.id, "corpus_version_id" => @corpus_id,
                                                     "pipeline_run_id" => map("pipeline_runs", run["id"]),
                                                     "status" => "building", "activation_state" => "candidate"))
        import_calls(run)
        graph = { "graph_version_id" => graph_id }
        table("chunk_extractions").each do |row|
          @ids["chunk_extractions"][row["id"]] = insert(ChunkExtraction, row.except("id").merge(graph).merge(
            "corpus_version_id" => @corpus_id, "pipeline_run_id" => map("pipeline_runs", row["pipeline_run_id"]),
            "chunk_id" => map("chunks", row["chunk_id"]), "llm_call_id" => map("llm_calls", row["llm_call_id"])
          ))
        end
        table("entities").each do |row|
          @ids["entities"][row["id"]] = insert(Entity, row.except("id").merge(graph))
        end
        insert_all(EntityAlias, table("entity_aliases").map do |row|
          row.except("id").merge(graph).merge("entity_id" => map("entities", row["entity_id"]))
        end)
        insert_all(EntityMention, table("entity_mentions").map do |row|
          row.except("id").merge(graph).merge("entity_id" => map("entities", row["entity_id"]),
                                              "chunk_extraction_id" => map("chunk_extractions", row["chunk_extraction_id"]),
                                              "chunk_id" => map("chunks", row["chunk_id"]))
        end)
        predicates = Predicate.pluck(:code, :id).to_h
        table("relations").each do |row|
          @ids["relations"][row["id"]] = insert(Relation, row.except("id", "predicate_code").merge(graph).merge(
            "subject_entity_id" => map("entities", row["subject_entity_id"]),
            "object_entity_id" => map("entities", row["object_entity_id"]),
            "predicate_id" => predicates.fetch(row["predicate_code"])
          ))
        end
        insert_all(RelationEvidence, table("relation_evidences").map do |row|
          row.except("id").merge(graph).merge("relation_id" => map("relations", row["relation_id"]),
                                              "chunk_extraction_id" => map("chunk_extractions", row["chunk_extraction_id"]),
                                              "chunk_id" => map("chunks", row["chunk_id"]))
        end)
        update(GraphVersion, graph_id, "status" => "consolidating", "consolidation_model" => source["consolidation_model"])
        update(GraphVersion, graph_id, source.slice("status", "finalized_at", "error_message", "updated_at"))
        close_run(run)
        @log.call("Graphe : #{table('entities').size} entités, #{table('relations').size} relations")
        GraphVersion.find(graph_id)
      end

      # ---------- Runs et appels IA ----------
      def open_run(run)
        return if @ids["pipeline_runs"].key?(run["id"])

        @ids["pipeline_runs"][run["id"]] = insert(PipelineRun, run.except("id", *RUN_RESULT, "updated_at").merge(
          "book_id" => @book.id, "corpus_version_id" => @corpus_id, "status" => "running", "updated_at" => run["created_at"]
        ))
      end

      def close_run(run)
        return if %w[running].include?(run["status"])

        update(PipelineRun, map("pipeline_runs", run["id"]), run.slice(*RUN_RESULT))
      end

      def import_calls(run)
        table("llm_calls").select { |c| c["pipeline_run_id"] == run["id"] }.each do |call|
          id = insert(LlmCall, call.except("id", *CALL_RESULT).merge(
            "corpus_version_id" => @corpus_id, "pipeline_run_id" => map("pipeline_runs", run["id"]),
            "status" => "in_flight", "updated_at" => call["created_at"]
          ))
          @ids["llm_calls"][call["id"]] = id
          update(LlmCall, id, call.slice(*CALL_RESULT)) unless call["status"] == "in_flight"
        end
      end

      # ---------- Écritures SQL (sans callbacks Active Record ; les triggers PostgreSQL s'appliquent) ----------
      def insert(model, attributes)
        model.insert!(attributes, returning: %w[id], record_timestamps: false).first["id"]
      end

      def insert_all(model, rows)
        rows.each_slice(500) { |slice| model.insert_all!(slice, record_timestamps: false) }
      end

      def update(model, id, attributes)
        model.where(id: id).update_all(attributes.merge("updated_at" => attributes["updated_at"] || Time.current))
      end

      def activate!(graph)
        no_active = !GraphVersion.exists?(book_id: @book.id, activation_state: "active")
        graph.activate! if no_active || @activate == :always
        @book.association(:active_graph_version).reset
      end

      def stats(graph)
        corpus = graph.corpus_version
        { book: @book.title, corpus_version_id: corpus.id, corpus_status: corpus.status,
          chunks: corpus.chunks.group(:level).count, summaries: corpus.corpus_summaries.group(:level).count,
          graph_version_id: graph.id, graph: "#{graph.status}/#{graph.activation_state}",
          entities: graph.entities.count, relations: graph.relations.count,
          llm_calls: LlmCall.where(corpus_version_id: corpus.id).count,
          # true : relancer roman:process sur ce PDF réutilise ce graphe (aucune extraction refaite)
          graph_reusable_by_pipeline: graph.prompt_sha256 ==
                                      KnowledgeGraph::Prompt.sha256(Predicate.active.order(:code).to_a) }
      end
    end
  end
end
