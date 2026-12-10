# Import d'un livre exporté par Roman::Transfer::Exporter, SANS aucun appel IA.
#   Roman::Transfer::Importer.call(path: "…roman.json.gz", book: book, activate: :auto)
#   (ou data: contenu déjà lu par Transfer.read). Le livre d'arrivée est résolu par Transfer::Receiver.
#
# Deux cas :
#  - import complet : ce PDF n'a pas encore de graphe abouti dans ce livre. Le cycle de vie normal est rejoué :
#      corpus importing -> chunking (chapitres, chunks) -> embedding -> sealed ; résumés (corpus scellé) ;
#      graphe building (extractions, entités, relations…) -> consolidating -> finalized ; backbone narratif
#      building (fiches) -> consolidating -> finalized. Les identifiants sont renumérotés.
#  - mise à jour : ce PDF est déjà importé avec le MÊME découpage (Transfer.fingerprint) et le MÊME graphe (même
#    prompt, mêmes entités). Seul ce qui manque est ajouté : séries de résumés absentes, backbone narratif absent.
#    Rien n'est modifié ni supprimé. Rien à ajouter : Transfer::UpToDate.
#  - remplacement : ce PDF est déjà importé, mais l'export vient d'un AUTRE traitement (livre retraité) et il est plus
#    récent que le graphe actif du livre : import complet comme nouvelle version, mise en service ; l'ancienne
#    version reste en base, archivée (conversations des lecteurs intactes). Export plus ancien : refus.
# Les gardes PostgreSQL (triggers d'immutabilité) restent actives. Les prédicats sont retrouvés par leur code.
# Tout se fait dans UNE transaction : en cas d'erreur, rien n'est importé.
module Roman
  module Transfer
    class Importer
      # Colonnes de cycle de vie : posées à l'état initial à l'insertion, puis à l'état final par transition.
      CALL_RESULT = %w[status response response_sha256 finish_reason http_status input_tokens output_tokens
                       cache_read_tokens duration_ms cost_usd error_message updated_at].freeze
      RUN_RESULT = %w[status finished_at error_message pause_reason paused_at updated_at].freeze
      MODELS = { CorpusVersion => "corpus_versions", PipelineRun => "pipeline_runs", LlmCall => "llm_calls",
                 Chapter => "chapters", Chunk => "chunks", CorpusSummary => "corpus_summaries",
                 GraphVersion => "graph_versions", ChunkExtraction => "chunk_extractions", Entity => "entities",
                 EntityAlias => "entity_aliases", EntityMention => "entity_mentions", Relation => "relations",
                 RelationEvidence => "relation_evidences", NarrativeBackbone => "narrative_backbones",
                 CharacterProfile => "character_profiles", NarrativeEvent => "narrative_events",
                 NarrativeParticipant => "narrative_participants", NarrativeEvidence => "narrative_evidences",
                 NarrativeBranchPoint => "narrative_branch_points" }.freeze
      # Absentes des exports au format 1 (backbone narratif), 2 (registre des événements) ou 3 (embranchements).
      OPTIONAL_TABLES = %w[narrative_backbones character_profiles narrative_events narrative_participants
                           narrative_evidences narrative_branch_points].freeze

      def self.call(book:, path: nil, data: nil, activate: :auto, log: ->(_msg) {})
        new(data || Transfer.read(path), book, activate, log).call
      end

      def initialize(data, book, activate, log)
        @data = data
        @book = book
        @activate = activate
        @log = log
        @ids = Hash.new { |hash, key| hash[key] = {} } # table -> { ancien id -> nouvel id }
      end

      def call
        check!
        target = existing_import
        target ? update!(*target) : import!
      end

      private

      def table(name)
        tables = @data.fetch("tables")
        OPTIONAL_TABLES.include?(name) ? tables.fetch(name, []) : tables.fetch(name)
      end

      def map(table, old_id) = old_id && @ids[table].fetch(old_id)
      def runs = (@runs ||= table("pipeline_runs").index_by { |r| r["id"] })
      def source_corpus = table("corpus_versions").first
      def source_graph = table("graph_versions").first

      # ---------- Contrôles préalables (aucune écriture) ----------
      def check!
        Transfer.check_format!(@data)

        MODELS.each do |model, name|
          unknown = (table(name).first&.keys.to_a - ["predicate_code"]) - Transfer.stored_columns(model)
          raise Error, "colonnes inconnues dans #{name} : #{unknown.join(', ')} (schéma différent)" if unknown.any?
        end

        missing = @data["predicates"].map { |p| p["code"] } - Predicate.pluck(:code)
        raise Error, "prédicats absents : #{missing.join(', ')} (lancer bin/rails db:seed)" if missing.any?
      end

      # [corpus, graphe] déjà présents et identiques à ceux de l'export (mise à jour), nil si ce PDF n'a pas encore
      # de graphe abouti dans ce livre (import complet). Un corpus du même PDF dont le graphe n'a jamais abouti
      # (traitement interrompu) ne bloque pas : l'import ajoute une version complète.
      def existing_import
        same_pdf = @book.corpus_versions.where(source_sha256: source_corpus["source_sha256"]).where.not(status: "failed")
        graphs = GraphVersion.where(corpus_version_id: same_pdf.select(:id), status: "finalized").includes(:corpus_version)
        return if graphs.none?

        print = Transfer.fingerprint(source_corpus, table("chapters").size,
                                     table("chunks").group_by { |c| c["level"] }.transform_values(&:size))
        match = graphs.order(:id).find do |graph|
          Transfer.corpus_fingerprint(graph.corpus_version) == print && same_graph?(graph)
        end
        return [match.corpus_version, match] if match

        replace_or_refuse!(graphs)
        nil
      end

      # Ce PDF est déjà importé ici, mais l'export vient d'un autre traitement (découpage ou graphe différents) : le
      # plus récent l'emporte (date de finalisation des graphes, conservée d'une base à l'autre).
      def replace_or_refuse!(graphs)
        current = @book.active_graph_version || graphs.max_by(&:finalized_at)
        exported = Time.zone.parse(source_graph["finalized_at"].to_s)
        if exported.nil? || exported <= current.finalized_at
          raise Error, "« #{@book.title} » a déjà dans cette base une version aussi récente de ce PDF " \
                       "(traitée le #{current.finalized_at.strftime('%d/%m/%Y')}), mais différente : rien n'est importé"
        end

        @replace = true
      end

      def same_graph?(graph)
        source_graph.values_at("prompt_sha256", "extraction_model") == [graph.prompt_sha256, graph.extraction_model] &&
          graph.relations.count == table("relations").size &&
          graph.entities.pluck(:entity_type, :normalized_name).to_set ==
            table("entities").to_set { |e| e.values_at("entity_type", "normalized_name") }
      end

      # ---------- Import complet ----------
      def import!
        graph = ActiveRecord::Base.transaction do
          import_corpus!
          import_summaries!(table("corpus_summaries"))
          graph = import_graph!
          import_backbone!(graph)
          graph
        end
        activate!(graph)
        stats(graph.reload, mode: @replace ? "remplacement" : "import complet")
      end

      # ---------- Mise à jour d'un import existant ----------
      def update!(corpus, graph)
        @corpus_id = corpus.id
        map_existing!(corpus, graph)
        added = ActiveRecord::Base.transaction do
          summaries = missing_summaries(corpus)
          import_summaries!(summaries)
          { summaries: summaries.size, **import_backbone!(graph) }
        end
        if added.values.all?(&:zero?)
          raise UpToDate, "ce fichier est une ancienne version de « #{@book.title} », déjà présente et remplacée " \
                          "depuis : rien à importer" unless graph.activation_state == "active"
          raise UpToDate, "« #{@book.title} » est déjà à jour : ce PDF est déjà importé, avec les mêmes résumés " \
                          "et le même backbone narratif"
        end

        @backbone&.reload&.promote!
        @log.call("Mise à jour : #{added[:summaries]} résumés, #{added[:character_profiles]} fiches personnages, " \
                  "#{added[:narrative_events]} événements")
        stats(graph.reload, mode: "mise à jour").merge(added: added)
      end

      # Anciens identifiants de l'export -> lignes existantes : chapitres par position, chunks par (niveau, position),
      # entités par (type, nom normalisé). Ces clés sont uniques par corpus / par graphe.
      def map_existing!(corpus, graph)
        chapters = corpus.chapters.pluck(:position, :id).to_h
        table("chapters").each { |row| @ids["chapters"][row["id"]] = chapters.fetch(row["position"]) }
        chunks = corpus.chunks.pluck(:level, :position, :id).to_h { |level, position, id| [[level, position], id] }
        table("chunks").each { |row| @ids["chunks"][row["id"]] = chunks.fetch([row["level"], row["position"]]) }
        entities = graph.entities.pluck(:entity_type, :normalized_name, :id).to_h { |type, name, id| [[type, name], id] }
        table("entities").each do |row|
          @ids["entities"][row["id"]] = entities.fetch([row["entity_type"], row["normalized_name"]])
        end
      end

      # Résumés de l'export absents du corpus existant (même niveau, même chapitre ou chunk, même prompt).
      # Les résumés déjà présents gardent leur identifiant local (cité par les sources des événements).
      def missing_summaries(corpus)
        present = corpus.corpus_summaries.pluck(:level, :chapter_id, :chunk_id, :prompt_sha256, :id)
                        .to_h { |level, chapter, chunk, sha, id| [[level, chapter, chunk, sha], id] }
        table("corpus_summaries").reject do |row|
          id = present[[row["level"], map("chapters", row["chapter_id"]), map("chunks", row["chunk_id"]),
                        row["prompt_sha256"]]]
          @ids["corpus_summaries"][row["id"]] = id if id
        end
      end

      # ---------- Corpus ----------
      def import_corpus!
        source = source_corpus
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
      def import_summaries!(rows)
        rows.group_by { |s| s["pipeline_run_id"] }.each do |run_id, summaries|
          run = runs.fetch(run_id)
          open_run(run)
          import_calls(run)
          summaries.each do |row|
            @ids["corpus_summaries"][row["id"]] = insert(CorpusSummary, row.except("id").merge(
              "corpus_version_id" => @corpus_id, "pipeline_run_id" => map("pipeline_runs", run_id),
              "chapter_id" => map("chapters", row["chapter_id"]), "chunk_id" => map("chunks", row["chunk_id"]),
              "llm_call_id" => map("llm_calls", row["llm_call_id"])
            ))
          end
          close_run(run)
        end
        @log.call("Résumés : #{rows.size}")
      end

      # ---------- Graphe ----------
      def import_graph!
        source = source_graph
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

      # ---------- Narrative Backbone (formats 2 et 3) ----------
      # Backbone finalisé de l'export, sauf si ce graphe a déjà un backbone finalisé de même empreinte.
      # Retourne le nombre de fiches personnages importées.
      # Retourne { character_profiles:, narrative_events: } ajoutés (zéros : rien à ajouter).
      def import_backbone!(graph)
        source = table("narrative_backbones").first
        none = { character_profiles: 0, narrative_events: 0 }
        return none unless source
        return none if graph.narrative_backbones.exists?(prompt_sha256: source["prompt_sha256"], status: "finalized")

        run = runs.fetch(source["pipeline_run_id"])
        open_run(run)
        id = insert(NarrativeBackbone, source.except("id", "finalized_at", "activated_at", "deactivated_at").merge(
          "book_id" => @book.id, "corpus_version_id" => @corpus_id, "graph_version_id" => graph.id,
          "pipeline_run_id" => map("pipeline_runs", run["id"]),
          "version" => NarrativeBackbone.where(book_id: @book.id).maximum(:version).to_i + 1,
          "status" => "building", "activation_state" => "candidate"
        ))
        import_calls(run)
        profiles = table("character_profiles").map do |row|
          row.except("id").merge("narrative_backbone_id" => id, "graph_version_id" => graph.id,
                                 "entity_id" => map("entities", row["entity_id"]),
                                 "llm_call_id" => map("llm_calls", row["llm_call_id"]))
        end
        insert_all(CharacterProfile, profiles)
        events = import_events!(id, graph)
        update(NarrativeBackbone, id, "status" => "consolidating")
        update(NarrativeBackbone, id, source.slice("status", "finalized_at", "updated_at"))
        close_run(run)
        @backbone = NarrativeBackbone.find(id)
        @log.call("Backbone narratif : #{profiles.size} fiches personnages, #{events} événements")
        { character_profiles: profiles.size, narrative_events: events }
      end

      # Registre des événements (format 3) : événements, participants (entités du graphe), preuves (micro-chunks).
      # Les résumés cités par les sources sont renumérotés ; un résumé non exporté n'y figure plus.
      def import_events!(backbone_id, graph)
        events = table("narrative_events")
        events.each do |row|
          sources = row["sources"].to_h
          if sources.key?("summary_ids")
            sources = sources.merge("summary_ids" => Array(sources["summary_ids"]).filter_map { |s| @ids["corpus_summaries"][s] })
          end
          @ids["narrative_events"][row["id"]] = insert(NarrativeEvent, row.except("id").merge(
            "narrative_backbone_id" => backbone_id, "corpus_version_id" => @corpus_id,
            "chapter_id" => map("chapters", row["chapter_id"]),
            "episode_chunk_id" => map("chunks", row["episode_chunk_id"]), "sources" => sources
          ))
        end
        insert_all(NarrativeParticipant, table("narrative_participants").map do |row|
          row.except("id").merge("narrative_backbone_id" => backbone_id, "graph_version_id" => graph.id,
                                 "narrative_event_id" => map("narrative_events", row["narrative_event_id"]),
                                 "entity_id" => map("entities", row["entity_id"]))
        end)
        insert_all(NarrativeEvidence, table("narrative_evidences").map do |row|
          row.except("id").merge("narrative_backbone_id" => backbone_id, "corpus_version_id" => @corpus_id,
                                 "narrative_event_id" => map("narrative_events", row["narrative_event_id"]),
                                 "chunk_id" => map("chunks", row["chunk_id"]),
                                 "llm_call_id" => map("llm_calls", row["llm_call_id"]))
        end)
        insert_all(NarrativeBranchPoint, table("narrative_branch_points").map do |row|
          row.except("id").merge("narrative_backbone_id" => backbone_id,
                                 "narrative_event_id" => map("narrative_events", row["narrative_event_id"]),
                                 "llm_call_id" => map("llm_calls", row["llm_call_id"]))
        end)
        events.size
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
          next if @ids["llm_calls"].key?(call["id"])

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
        graph.activate! if no_active || @replace || @activate == :always
        @book.association(:active_graph_version).reset
        @backbone&.reload&.promote!
      end

      def stats(graph, mode:)
        corpus = graph.corpus_version
        backbone = graph.narrative_backbones.find_by(activation_state: "active")
        { book: @book.title, book_id: @book.id, mode: mode, corpus_version_id: corpus.id, corpus_status: corpus.status,
          chunks: corpus.chunks.group(:level).count, summaries: corpus.corpus_summaries.group(:level).count,
          graph_version_id: graph.id, graph: "#{graph.status}/#{graph.activation_state}",
          entities: graph.entities.count, relations: graph.relations.count,
          character_profiles: backbone&.character_profiles&.count.to_i,
          narrative_events: backbone&.narrative_events&.count.to_i,
          llm_calls: LlmCall.where(corpus_version_id: corpus.id).count,
          # true : relancer roman:process sur ce PDF réutilise ce graphe (aucune extraction refaite)
          graph_reusable_by_pipeline: graph.prompt_sha256 ==
                                      KnowledgeGraph::Prompt.sha256(Predicate.active.order(:code).to_a) }
      end
    end
  end
end
