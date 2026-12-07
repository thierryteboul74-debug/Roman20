# Export d'un livre traité (voir Roman::Transfer). Lecture seule : aucune écriture en base, aucun appel IA.
#   Roman::Transfer::Exporter.call(book: book, path: "tmp/exports/tour_du_monde.roman.json.gz")
module Roman
  module Transfer
    class Exporter
      def self.call(book:, path:, graph: nil)
        new(book, graph || book.active_graph_version).call(path.to_s)
      end

      def initialize(book, graph)
        raise Error, "le livre « #{book.title} » n'a pas de graphe actif : rien à exporter" unless graph
        raise Error, "le graphe #{graph.id} n'est pas finalisé" unless graph.status == "finalized"

        @book = book
        @graph = graph
        @corpus = graph.corpus_version
      end

      def call(path)
        data = payload
        FileUtils.mkdir_p(File.dirname(path))
        Zlib::GzipWriter.open(path) { |gz| gz.write(JSON.generate(data)) }
        data[:tables].transform_values(&:size).merge(file: path, bytes: File.size(path))
      end

      private

      def payload
        summaries = CorpusSummary.where(corpus_version_id: @corpus.id)
        run_ids = [@corpus.pipeline_run_id, @graph.pipeline_run_id, *summaries.distinct.pluck(:pipeline_run_id)].uniq
        graph_scope = { graph_version_id: @graph.id }
        {
          format: FORMAT, format_version: FORMAT_VERSION, exported_at: Time.current.iso8601(6),
          source: { book_title: @book.title, author: [@book.author&.first_name, @book.author&.last_name].compact.join(" "),
                    corpus_version_id: @corpus.id, graph_version_id: @graph.id,
                    schema_version: ActiveRecord::Base.connection_pool.migration_context.current_version },
          book: BookSheet.dump(@book),
          predicates: Predicate.where(id: Relation.where(graph_scope).select(:predicate_id)).order(:code)
                               .map { |p| p.attributes.slice("code", "label", "category", "is_symmetric") },
          tables: {
            corpus_versions: rows(CorpusVersion.where(id: @corpus.id)),
            pipeline_runs: rows(PipelineRun.where(id: run_ids)),
            llm_calls: rows(LlmCall.where(pipeline_run_id: run_ids)),
            chapters: rows(Chapter.where(corpus_version_id: @corpus.id)),
            # Parents avant enfants : macro, puis méso, puis micro.
            chunks: rows(Chunk.where(corpus_version_id: @corpus.id)
                              .order(Arel.sql("CASE level WHEN 'macro' THEN 0 WHEN 'meso' THEN 1 ELSE 2 END"), :id)),
            corpus_summaries: rows(summaries),
            graph_versions: rows(GraphVersion.where(id: @graph.id)),
            chunk_extractions: rows(ChunkExtraction.where(graph_scope)),
            entities: rows(Entity.where(graph_scope)),
            entity_aliases: rows(EntityAlias.where(graph_scope)),
            entity_mentions: rows(EntityMention.where(graph_scope)),
            relations: rows(Relation.where(graph_scope), extra: :predicate_code),
            relation_evidences: rows(RelationEvidence.where(graph_scope))
          }
        }
      end

      # Une ligne = un Hash { colonne => valeur } (dates en ISO 8601 à la microseconde).
      def rows(scope, extra: nil)
        columns = Transfer.stored_columns(scope.klass)
        codes = Predicate.pluck(:id, :code).to_h if extra == :predicate_code
        relation = scope.order_values.empty? ? scope.order(:id) : scope
        relation.select(*columns).map do |record|
          row = columns.index_with { |column| serialize(record[column]) }
          row["predicate_code"] = codes.fetch(record.predicate_id) if codes
          row
        end
      end

      def serialize(value)
        value.respond_to?(:iso8601) ? value.iso8601(6) : value
      end
    end
  end
end
