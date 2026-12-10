# Orchestrateur du parcours complet, SANS intervention manuelle :
#   PDF -> version de corpus -> embeddings -> scellement -> résumés (chapitres + synopsis, étape 4.5)
#   -> graphe (extraction, consolidation, finalisation) -> activation (si le livre n'a pas de graphe actif)
#   -> backbone narratif du graphe actif (Roman::BuildBackboneJob, en arrière-plan : le livre est déjà prêt).
# Chaque étape est idempotente : relancer reprend là où le traitement s'était arrêté, sans
# repayer ce qui a déjà été fait. `extraction_limit` permet un essai partiel (le graphe reste
# alors en construction, et un nouvel appel le complète).
module Roman
  class Pipeline
    Result = Struct.new(:corpus_version, :graph_version, :status, :remaining_extractions, keyword_init: true)

    # PDF sans texte exploitable (scan, images seules) : aucun passage n'a pu être découpé.
    # La version de corpus est marquée « failed » avec NO_TEXT_MESSAGE, que le lecteur voit sur la page d'analyse.
    class NoText < StandardError; end
    NO_TEXT_MESSAGE = "Ce PDF ne contient pas de texte exploitable : c'est probablement un scan (des images de pages). " \
                      "Roman 2.0 a besoin d'un PDF dont le texte peut être sélectionné."

    # activate: :auto (le graphe n'est activé que si le livre n'en a aucun d'actif)
    #           :always (le nouveau graphe remplace le graphe actif, qui est archivé)
    # reprocess: true -> nouvelle version de corpus si l'existante vient d'un pipeline antérieur (nettoyage…).
    def self.process!(book:, pdf_path:, extraction_limit: nil, activate: :auto, reprocess: false, log: ->(_msg) {})
      new(book, pdf_path, log, activate, reprocess).process!(extraction_limit: extraction_limit)
    end

    # Reprise d'un traitement inachevé SANS le PDF (non conservé) : le texte de la version de corpus est déjà
    # extrait et découpé (CorpusVersion#text_ingested?) ; embeddings, résumés et graphe ne lisent que la base.
    def self.resume!(corpus:, extraction_limit: nil, log: ->(_msg) {})
      raise ArgumentError, "texte non extrait : le PDF doit être réimporté" unless corpus.text_ingested?

      new(corpus.book, nil, log).resume!(corpus, extraction_limit: extraction_limit)
    end

    def initialize(book, pdf_path, log, activate = :auto, reprocess = false)
      @book = book
      @pdf_path = pdf_path
      @log = log
      @activate = activate
      @reprocess = reprocess
    end

    def process!(extraction_limit: nil)
      continue!(ingest!, extraction_limit)
    end

    def resume!(corpus, extraction_limit: nil)
      continue!(complete_ingestion!(corpus), extraction_limit)
    end

    private

    def continue!(corpus, extraction_limit)
      summarize!(corpus)
      graph = open_or_reuse_graph(corpus)
      return finished(corpus, graph) if graph.status == "finalized"

      remaining = extract!(graph, extraction_limit)
      if remaining.positive?
        return Result.new(corpus_version: corpus, graph_version: graph, status: :partial,
                          remaining_extractions: remaining)
      end

      consolidate_and_finalize!(graph)
      finished(corpus, graph)
    end

    def ingest!
      complete_ingestion!(Ingestion::Importer.call(book: @book, pdf_path: @pdf_path, reprocess: @reprocess))
    end

    # Embeddings manquants puis scellement (rien à faire pour une version déjà scellée).
    def complete_ingestion!(corpus)
      @log.call("Corpus v#{corpus.version} (#{corpus.status}) : #{corpus.chunks.micro.count} micro-chunks")
      return corpus if corpus.status == "sealed"

      # Sans micro-chunk, la base refuserait le scellement : on s'arrête avant, proprement, sans appel IA.
      if corpus.chunks.micro.none?
        corpus.fail!(NO_TEXT_MESSAGE)
        raise NoText, NO_TEXT_MESSAGE
      end

      count = Ingestion::Embedder.call(corpus) { |done, total| @log.call("Embeddings : lot #{done}/#{total}") }
      @log.call("Embeddings calculés : #{count}")
      corpus.seal!
      corpus
    end

    def summarize!(corpus)
      stats = Summaries::Summarizer.call(corpus, log: @log)
      macros = Summaries::MacroSummarizer.call(corpus, log: @log)
      @log.call("Résumés : #{stats[:chapters]} chapitres, #{macros} épisodes macro, " \
                "synopsis #{stats[:book].positive? ? 'présent' : 'absent'}")
    end

    # Reprend un graphe en construction, réutilise un graphe finalisé avec le même prompt, le même
    # modèle et la même stratégie de consolidation, sinon en crée un nouveau (les réponses LLM déjà
    # payées sont alors rejouées depuis le cache, à coût nul).
    def open_or_reuse_graph(corpus)
      sha = KnowledgeGraph::Prompt.sha256(Predicate.active.order(:code).to_a)
      model = RomanAi.config.kg_extraction.model
      graphs = corpus.graph_versions.where(prompt_sha256: sha, extraction_model: model)
      reusable = graphs.where(status: "building")
                       .or(graphs.where(status: %w[consolidating finalized],
                                        consolidation_model: RomanAi.config.kg_consolidation.strategy))
      graph = reusable.order(:id).last
      graph ||= GraphVersion.start_build!(corpus_version: corpus, prompt_sha256: sha,
                                          chunks_expected: corpus.chunks.micro.count)
      @log.call("Graphe #{graph.id} (#{graph.status})")
      graph
    end

    def extract!(graph, limit)
      return 0 unless graph.status == "building"

      remaining = KnowledgeGraph::Extractor.call(graph, limit: limit)
      @log.call("Extraction : #{graph.chunk_extractions.where(status: 'succeeded').count} réussies, #{remaining} restantes")
      remaining
    end

    def consolidate_and_finalize!(graph)
      graph.start_consolidation! if graph.status == "building"
      stats = KnowledgeGraph::Consolidator.call(graph) if graph.entities.none?
      @log.call("Consolidation : #{stats || 'déjà faite'}")
      graph.finalize!
      @log.call("Graphe #{graph.id} finalisé")
    end

    def finished(corpus, graph)
      graph.reload
      # Requête directe (et non l'association, qui garderait en cache « aucun graphe actif »).
      no_active = !GraphVersion.exists?(book_id: @book.id, activation_state: "active")
      graph.activate! if graph.activation_state == "candidate" && (no_active || @activate == :always)
      @book.association(:active_graph_version).reset
      @log.call("Graphe #{graph.id} : #{graph.reload.activation_state}")
      # Étape complémentaire, en arrière-plan : Narrative Backbone (fiches personnages…) du graphe en service.
      if graph.activation_state == "active"
        Roman::BuildBackboneJob.perform_later(graph.id)
        @log.call("Backbone narratif : construction programmée")
      end
      Result.new(corpus_version: corpus, graph_version: graph, status: :ready, remaining_extractions: 0)
    end
  end
end
