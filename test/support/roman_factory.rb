# Fabrique de données Roman 2.0 pour les tests : livre -> corpus scellé -> graphe.
module RomanFactory
  SENTENCES = [
    "Phileas Fogg habitait Saville-row.",
    "Passepartout entra au service de Fogg.",
    "Ils partirent pour Suez."
  ].freeze
  TEXT = SENTENCES.join(" ")
  PROMPT_SHA = "a" * 64

  def roman_book!(title: "Le Tour du monde #{SecureRandom.hex(4)}")
    Book.create!(title: title, author: Author.create!(last_name: "Verne"))
  end

  def vector_for(index)
    Array.new(RomanAi.config.embeddings.dimensions) { |i| i == index ? 1.0 : 0.0 }
  end

  # Corpus : 1 chapitre, 1 macro, 1 méso, 3 micro-chunks (une phrase chacun), embeddings, scellé.
  def sealed_corpus!(book = roman_book!, seal: true, sha: SecureRandom.hex(32))
    corpus = CorpusVersion.start_ingestion!(book: book, source_filename: "tour.pdf", source_sha256: sha)
    corpus.update!(status: "chunking", content: TEXT)
    chapter = corpus.chapters.create!(position: 0, title: "Chapitre I", start_char: 0, end_char: TEXT.length)
    whole = { corpus_version: corpus, chapter: chapter, position: 0, content: TEXT, start_char: 0, end_char: TEXT.length }
    macro = Chunk.create!(whole.merge(level: "macro"))
    meso = Chunk.create!(whole.merge(level: "meso", parent: macro))
    SENTENCES.each_with_index do |sentence, i|
      start = TEXT.index(sentence)
      Chunk.create!(corpus_version: corpus, chapter: chapter, level: "micro", parent: meso, position: i,
                    content: sentence, start_char: start, end_char: start + sentence.length)
    end
    corpus.update!(status: "embedding")
    corpus.chunks.micro.order(:position).each_with_index do |chunk, i|
      chunk.update!(embedding: vector_for(i), embedded_at: Time.current)
    end
    corpus.seal! if seal
    corpus.reload
  end

  def building_graph!(corpus)
    GraphVersion.start_build!(corpus_version: corpus, prompt_sha256: PROMPT_SHA, chunks_expected: corpus.chunks.micro.count)
  end

  def predicate!(code = "accompagne")
    Predicate.find_or_create_by!(code: code) { |p| p.label = code; p.category = "social" }
  end

  # Remplit un graphe en construction : 1 extraction réussie par micro-chunk, 2 entités avec mention,
  # 1 relation avec sa preuve. Retourne un Hash des objets créés.
  def populate_graph!(graph)
    micros = graph.corpus_version.chunks.micro.order(:position).to_a
    extractions = micros.map do |chunk|
      call = LlmCall.create!(corpus_version: graph.corpus_version, pipeline_run: graph.pipeline_run,
                             purpose: "kg_extraction", provider: "openai", model: "gpt-4o-mini",
                             request: { chunk_id: chunk.id }, request_sha256: SecureRandom.hex(32))
      call.succeed!(response: "{}", input_tokens: 100, output_tokens: 50, cost_usd: 0.0007)
      ChunkExtraction.create!(graph_version: graph, chunk: chunk, llm_call: call, status: "succeeded", result: {})
    end
    fogg = Entity.create!(graph_version: graph, name: "Phileas Fogg", entity_type: "character")
    passepartout = Entity.create!(graph_version: graph, name: "Passepartout", entity_type: "character")
    EntityMention.create!(graph_version: graph, entity: fogg, chunk_extraction: extractions[0], chunk: micros[0],
                          surface_text: "Phileas Fogg", start_char: 0, end_char: 12)
    EntityMention.create!(graph_version: graph, entity: passepartout, chunk_extraction: extractions[1], chunk: micros[1],
                          surface_text: "Passepartout", start_char: 0, end_char: 12)
    relation = Relation.create!(graph_version: graph, subject_entity: passepartout, predicate: predicate!,
                                object_entity: fogg, assertion_type: "explicit", score_evidence_nature: 100,
                                score_evidence_quality: 80, score_corroboration: 50, score_extraction: 60)
    RelationEvidence.create!(graph_version: graph, relation: relation, chunk_extraction: extractions[1], chunk: micros[1],
                             quote: micros[1].content, start_char: 0, end_char: micros[1].content.length,
                             assertion_type: "explicit", quality_score: 90, extraction_confidence: 80)
    { micros: micros, extractions: extractions, fogg: fogg, passepartout: passepartout, relation: relation }
  end

  def finalized_graph!(book = roman_book!)
    graph = building_graph!(sealed_corpus!(book))
    data = populate_graph!(graph)
    graph.start_consolidation!
    graph.finalize!
    [graph.reload, data]
  end

  # Le refus doit venir de PostgreSQL (trigger, CHECK, FK) avec le message ou la contrainte attendus.
  def assert_db_rejects(expected)
    error = assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.transaction(requires_new: true) { yield }
    end
    assert_match expected, error.message
    error
  end

  # Tests NON transactionnels (concurrence) : les données sont réellement validées, et les tables
  # protégées refusent DELETE et TRUNCATE. Nettoyage réservé aux tests : on désactive le temps d'une
  # transaction les triggers de garde, on vide les tables, puis on les réactive (ENABLE ALWAYS).
  CLEANUP_TABLES = (Roman::Integrity::PROTECTED_TABLES +
                    %w[message_sources books authors users active_storage_attachments active_storage_blobs]).freeze

  def purge_committed_roman_data!
    connection = ActiveRecord::Base.connection
    connection.transaction do
      Roman::Integrity::PROTECTED_TABLES.each do |table|
        connection.execute("ALTER TABLE #{table} DISABLE TRIGGER #{table}_guard, DISABLE TRIGGER #{table}_no_truncate")
      end
      connection.execute("TRUNCATE #{CLEANUP_TABLES.join(', ')} RESTART IDENTITY CASCADE")
      Roman::Integrity::PROTECTED_TABLES.each do |table|
        connection.execute("ALTER TABLE #{table} ENABLE ALWAYS TRIGGER #{table}_guard, ENABLE ALWAYS TRIGGER #{table}_no_truncate")
      end
    end
  end
end
