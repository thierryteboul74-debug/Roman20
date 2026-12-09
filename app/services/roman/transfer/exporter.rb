# Export d'un livre traité (voir Roman::Transfer). Lecture seule : aucune écriture en base, aucun appel IA.
#   Roman::Transfer::Exporter.call(book: book, path: "tmp/exports/tour_du_monde.roman.json.gz")
# Retour : nombre de lignes par table, chemin et taille du fichier.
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

      # Écriture en flux, table par table et par lots : la mémoire reste bornée même pour un gros livre (dyno Heroku).
      def call(path)
        FileUtils.mkdir_p(File.dirname(path))
        counts = {}
        Zlib::GzipWriter.open(path) do |gz|
          gz.write(JSON.generate(header).delete_suffix("}"))
          gz.write(%(,"tables":{))
          tables.each_with_index do |(name, scope, extra), index|
            gz.write("#{',' if index.positive?}#{JSON.generate(name.to_s)}:[")
            counts[name] = write_rows(gz, scope, extra)
            gz.write("]")
          end
          gz.write("}}")
        end
        counts.merge(file: path, bytes: File.size(path))
      end

      private

      BATCH = 200

      def header
        {
          format: FORMAT, format_version: FORMAT_VERSION, exported_at: Time.current.iso8601(6),
          source: { book_title: @book.title, author: [@book.author&.first_name, @book.author&.last_name].compact.join(" "),
                    corpus_version_id: @corpus.id, graph_version_id: @graph.id,
                    schema_version: ActiveRecord::Base.connection_pool.migration_context.current_version },
          book: BookSheet.dump(@book),
          predicates: Predicate.where(id: Relation.where(graph_version_id: @graph.id).select(:predicate_id)).order(:code)
                               .map { |p| p.attributes.slice("code", "label", "category", "is_symmetric") }
        }
      end

      # [nom, requête, colonne ajoutée] dans l'ordre d'import (parents avant enfants).
      def tables
        summaries = served_summaries
        backbone = @graph.narrative_backbones.find_by(status: "finalized", activation_state: "active")
        run_ids = [@corpus.pipeline_run_id, @graph.pipeline_run_id, *summaries.distinct.pluck(:pipeline_run_id),
                   backbone&.pipeline_run_id].compact.uniq
        graph_scope = { graph_version_id: @graph.id }
        [
          [:corpus_versions, CorpusVersion.where(id: @corpus.id)],
          [:pipeline_runs, PipelineRun.where(id: run_ids)],
          [:llm_calls, LlmCall.where(pipeline_run_id: run_ids)],
          [:chapters, Chapter.where(corpus_version_id: @corpus.id)],
          # Parents avant enfants : macro, puis méso, puis micro.
          [:chunks, Chunk.where(corpus_version_id: @corpus.id)
                         .order(Arel.sql("CASE level WHEN 'macro' THEN 0 WHEN 'meso' THEN 1 ELSE 2 END"), :id)],
          [:corpus_summaries, summaries],
          [:graph_versions, GraphVersion.where(id: @graph.id)],
          [:chunk_extractions, ChunkExtraction.where(graph_scope)],
          [:entities, Entity.where(graph_scope)],
          [:entity_aliases, EntityAlias.where(graph_scope)],
          [:entity_mentions, EntityMention.where(graph_scope)],
          [:relations, Relation.where(graph_scope), :predicate_code],
          [:relation_evidences, RelationEvidence.where(graph_scope)],
          [:narrative_backbones, NarrativeBackbone.where(id: backbone&.id)],
          [:character_profiles, CharacterProfile.where(narrative_backbone_id: backbone&.id)],
          [:narrative_events, NarrativeEvent.where(narrative_backbone_id: backbone&.id)],
          [:narrative_participants, NarrativeParticipant.where(narrative_backbone_id: backbone&.id)],
          [:narrative_evidences, NarrativeEvidence.where(narrative_backbone_id: backbone&.id)],
          [:narrative_branch_points, NarrativeBranchPoint.where(narrative_backbone_id: backbone&.id).order(:rank)]
        ]
      end

      # Séries de résumés en service (Roman::Rag::Retriever) : les séries remplacées n'ont plus d'usage ailleurs.
      def served_summaries
        shas = [Roman::Rag::Retriever.chapter_summaries(@corpus), Roman::Rag::Retriever.macro_summaries(@corpus)]
               .map { |scope| scope.pick(:prompt_sha256) }.compact
        CorpusSummary.where(corpus_version_id: @corpus.id, prompt_sha256: shas)
      end

      # Une ligne = un objet JSON { colonne => valeur } (dates en ISO 8601 à la microseconde). Retourne le nombre de
      # lignes écrites. Lots en LIMIT/OFFSET : l'ordre demandé (chunks : parents d'abord) est conservé.
      def write_rows(io, scope, extra)
        columns = Transfer.stored_columns(scope.klass)
        codes = Predicate.pluck(:id, :code).to_h if extra == :predicate_code
        relation = (scope.order_values.empty? ? scope.order(:id) : scope).select(*columns)
        count = 0
        loop do
          batch = relation.limit(BATCH).offset(count).to_a
          batch.each do |record|
            row = columns.index_with { |column| serialize(record[column]) }
            row["predicate_code"] = codes.fetch(record.predicate_id) if codes
            io.write("#{',' if count.positive?}#{JSON.generate(row)}")
            count += 1
          end
          break if batch.size < BATCH
        end
        count
      end

      def serialize(value)
        value.respond_to?(:iso8601) ? value.iso8601(6) : value
      end
    end
  end
end
