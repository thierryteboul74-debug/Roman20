# Volume de la base face à son plafond (Heroku : 1 Go), pour la page Transferts (admin). Lecture seule.
#   Roman::DatabaseFootprint.call
# - Taille réelle : pg_database_size (ce que mesure l'hébergeur ; index, TOAST et file de tâches compris).
# - Par livre, ESTIMATION : lignes du livre × taille moyenne d'une ligne de leur table (index compris). Deux parts :
#     en service : corpus du graphe actif, ses séries de résumés en service, graphe et backbone actifs, leurs runs ;
#     remplacé   : tout le reste (anciennes versions de corpus et de graphe, séries de résumés et backbones
#                  remplacés, traitements interrompus). Rien ne le sert plus aux lecteurs.
# Après suppression de lignes, PostgreSQL réutilise la place libérée mais pg_database_size ne baisse qu'après
# un VACUUM FULL des tables concernées.
module Roman
  class DatabaseFootprint
    DEFAULT_CAP_MB = 1024

    Line = Struct.new(:book, :served_bytes, :superseded_bytes, keyword_init: true) do
      def total_bytes = served_bytes + superseded_bytes
    end

    Result = Struct.new(:database_bytes, :cap_bytes, :lines, keyword_init: true) do
      def books_bytes = lines.sum(&:total_bytes)
      def superseded_bytes = lines.sum(&:superseded_bytes)
      # Conversations, comptes, cache, file de tâches… et l'écart d'estimation.
      def other_bytes = [database_bytes - books_bytes, 0].max
      def ratio = database_bytes.fdiv(cap_bytes)
      def line_for(book) = lines.find { |line| line.book.id == book.id }
    end

    def self.call = new.call

    def self.cap_bytes = Integer(ENV.fetch("ROMAN_DATABASE_CAP_MB", DEFAULT_CAP_MB)) * 1024 * 1024

    def call
      bytes = Hash.new { |hash, key| hash[key] = { true => 0, false => 0 } } # book_id -> { en service ?: octets }
      tables.each do |model, join, book_column, served|
        average = row_bytes(model)
        next if average.zero?

        scope = join ? model.unscoped.joins(join) : model.unscoped
        scope.group(Arel.sql(book_column), Arel.sql("COALESCE(#{served}, FALSE)")).count
             .each { |(book_id, in_service), rows| bytes[book_id][in_service] += (rows * average).round }
      end
      lines = Book.where(id: bytes.keys).order(:title).map do |book|
        Line.new(book: book, served_bytes: bytes[book.id][true], superseded_bytes: bytes[book.id][false])
      end
      Result.new(database_bytes: database_size, cap_bytes: self.class.cap_bytes, lines: lines)
    end

    private

    def connection = ActiveRecord::Base.connection

    def database_size = connection.select_value("SELECT pg_database_size(current_database())").to_i

    # Taille moyenne d'une ligne, index et TOAST compris (0 si la table est vide).
    def row_bytes(model)
      rows = model.unscoped.count
      return 0 if rows.zero?

      connection.select_value("SELECT pg_total_relation_size(#{connection.quote(model.table_name)})").to_i.fdiv(rows)
    end

    # [modèle, jointure vers le livre, colonne du livre, condition « en service »]
    def tables
      corpus = in_list("corpus_versions.id", served_corpus_ids)
      graph = in_list("graph_versions.id", active_graph_ids)
      by_corpus = ->(table) { "JOIN corpus_versions ON corpus_versions.id = #{table}.corpus_version_id" }
      by_graph = ->(table) { "JOIN graph_versions ON graph_versions.id = #{table}.graph_version_id" }
      [
        [CorpusVersion, nil, "corpus_versions.book_id", corpus],
        [Chapter, by_corpus["chapters"], "corpus_versions.book_id", corpus],
        [Chunk, by_corpus["chunks"], "corpus_versions.book_id", corpus],
        [CorpusSummary, by_corpus["corpus_summaries"], "corpus_versions.book_id", served_summaries_condition],
        [GraphVersion, nil, "graph_versions.book_id", graph],
        *[ChunkExtraction, Entity, EntityAlias, EntityMention, Relation, RelationEvidence].map do |model|
          [model, by_graph[model.table_name], "graph_versions.book_id", graph]
        end,
        [NarrativeBackbone, nil, "narrative_backbones.book_id", in_list("narrative_backbones.id", active_backbone_ids)],
        *[CharacterProfile, NarrativeEvent, NarrativeParticipant, NarrativeEvidence].map do |model|
          [model, "JOIN narrative_backbones ON narrative_backbones.id = #{model.table_name}.narrative_backbone_id",
           "narrative_backbones.book_id", in_list("narrative_backbones.id", active_backbone_ids)]
        end,
        [PipelineRun, nil, "pipeline_runs.book_id", in_list("pipeline_runs.id", served_run_ids)],
        [LlmCall, "JOIN pipeline_runs ON pipeline_runs.id = llm_calls.pipeline_run_id", "pipeline_runs.book_id",
         in_list("pipeline_runs.id", served_run_ids)]
      ]
    end

    def in_list(column, ids) = ids.any? ? "#{column} IN (#{ids.map(&:to_i).join(', ')})" : "FALSE"

    def active_graphs = (@active_graphs ||= GraphVersion.where(activation_state: "active").to_a)
    def active_graph_ids = active_graphs.map(&:id)
    def served_corpus_ids = active_graphs.map(&:corpus_version_id)
    def active_backbones = (@active_backbones ||= NarrativeBackbone.active.to_a)
    def active_backbone_ids = active_backbones.map(&:id)

    # (corpus, empreinte de prompt) des séries de résumés que le Retriever sert.
    def served_summary_series
      @served_summary_series ||= CorpusVersion.where(id: served_corpus_ids).select(:id, :book_id).flat_map do |corpus|
        [Roman::Rag::Retriever.chapter_summaries(corpus), Roman::Rag::Retriever.macro_summaries(corpus)]
          .filter_map { |scope| scope.pick(:prompt_sha256) }.map { |sha| [corpus.id, sha] }
      end
    end

    def served_summaries_condition
      return "FALSE" if served_summary_series.empty?

      pairs = served_summary_series.map { |id, sha| "(#{id.to_i}, #{connection.quote(sha)})" }
      "(corpus_summaries.corpus_version_id, corpus_summaries.prompt_sha256) IN (#{pairs.join(', ')})"
    end

    def served_run_ids
      @served_run_ids ||= [
        *CorpusVersion.where(id: served_corpus_ids).pluck(:pipeline_run_id),
        *active_graphs.map(&:pipeline_run_id),
        *active_backbones.map(&:pipeline_run_id),
        *served_summary_series.flat_map do |id, sha|
          CorpusSummary.where(corpus_version_id: id, prompt_sha256: sha).distinct.pluck(:pipeline_run_id)
        end
      ].compact.uniq
    end
  end
end
