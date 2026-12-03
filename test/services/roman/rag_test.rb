require "test_helper"

# Chatbot RAG + GraphRAG : recherche hybride, rerank, réponse et sources enregistrées.
class Roman::RagTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    user = User.create!(email: "rag-#{SecureRandom.hex(3)}@example.com", password: "password123")
    @chat = Chat.create!(book: @book, user: user, title: "Questions")
    @graph = @book.active_graph_version
  end

  test "analyse de la question : intention et mots-clés" do
    analysis = Roman::Rag::QueryAnalyzer.call("Qui est Passepartout ?")
    assert_equal :identification, analysis.intent
    assert_equal ["Passepartout"], analysis.keywords
    assert_equal :causality, Roman::Rag::QueryAnalyzer.call("Pourquoi Fogg part-il ?").intent
    typographic = Roman::Rag::QueryAnalyzer.call("Qu’est-ce que « Mongolia » dans le récit ?")
    assert_equal :explanation, typographic.intent
    assert_equal ["Mongolia"], typographic.keywords
    assert_equal %w[Inde Fogg], Roman::Rag::QueryAnalyzer.call("Que fait Fogg dans l’Inde ?").keywords.sort.reverse
  end

  test "recherche : canaux vecteur, plein texte et graphe fusionnés (RRF)" do
    retrieval = Roman::Rag::Retriever.new(@graph, chat: @chat).call("Qui est Passepartout ?")
    assert_includes retrieval.active_channels, :graph
    assert_includes retrieval.active_channels, :text_question
    assert retrieval.candidates.any?
    assert retrieval.candidates.all? { |c| c.chunk.corpus_version_id == @graph.corpus_version_id && c.chunk.level == "meso" }
    assert_equal retrieval.candidates.map { |c| c.chunk.id }.uniq.size, retrieval.candidates.size, "une unité par méso"
    retrieval.candidates.each { |c| assert_equal [c.chunk.id], Chunk.where(id: c.micro_ids).distinct.pluck(:parent_id) }
    assert retrieval.candidates.each_cons(2).all? { |a, b| a.rrf_score >= b.rrf_score }
    assert retrieval.facts.any? { |r| r.subject_entity.name == "Passepartout" }
    assert retrieval.entity_matches.any?
  end

  test "question sur deux entités : les faits qui les relient passent en premier" do
    retrieval = Roman::Rag::Retriever.new(@graph, chat: @chat).call("Quel est le lien entre Passepartout et Phileas Fogg ?")
    first = retrieval.facts.first
    assert_equal ["Passepartout", "Phileas Fogg"], [first.subject_entity.name, first.object_entity.name].sort
  end

  test "rerank indisponible : l'ordre RRF est conservé (dégradation douce)" do
    retrieval = Roman::Rag::Retriever.new(@graph, chat: @chat).call("Qui est Passepartout ?")
    install_fake_ai!(fail_on: ->(_) { true })
    ranked = Roman::Rag::Reranker.new(chat: @chat).call("Qui est Passepartout ?", retrieval.candidates, intent: :identification)
    assert ranked.all? { |c| c.rerank_score.nil? && c.final_score == c.normalized_rrf }
  end

  test "réponse : message assistant, sources (chunks et faits) et dépenses réglées" do
    answer = Roman::Rag::Answerer.new(@chat).call("Qui est Passepartout ?")
    assert_equal "assistant", answer.role
    assert_match "[S1]", answer.content
    sources = MessageSource.where(message_id: answer.id) # le modèle Message de l'équipe ne déclare pas l'association
    chunk_sources = sources.where(source_type: "chunk")
    assert chunk_sources.any?
    assert_equal (1..chunk_sources.count).to_a, chunk_sources.pluck(:rank)
    assert sources.where(source_type: "relation").any?
    assert sources.all? { |s| s.graph_version_id == @graph.id }
    assert sources.where(source_type: "summary").any?
    purposes = AiSpendEntry.where(chat_id: @chat.id).pluck(:purpose, :status)
    assert_equal [%w[chat_answer settled], %w[query_embedding settled], %w[rerank settled]], purposes.sort
  end

  test "sans graphe actif : erreur explicite" do
    other = Chat.create!(book: roman_book!, user: @chat.user, title: "Vide")
    assert_raises(Roman::Rag::Answerer::NoActiveGraph) { Roman::Rag::Answerer.new(other).call("Qui ?") }
  end

  test "portée et intention des questions de la campagne d'évaluation" do
    expected = { "G1" => %i[general global], "G2" => %i[general global], "P2" => %i[interpretation local],
                 "L1" => %i[interpretation local], "E1" => %i[interpretation local], "F3" => %i[causality local] }
    questions = YAML.load_file(Rails.root.join("evaluation/questions_tour_du_monde_v1.yml"))["questions"].index_by { |q| q["id"] }
    expected.each do |id, (intent, scope)|
      analysis = Roman::Rag::QueryAnalyzer.call(questions.fetch(id)["question"])
      assert_equal [intent, scope], [analysis.intent, analysis.scope], id
    end
  end

  def context_for(question)
    retrieval = Roman::Rag::Retriever.new(@graph, chat: @chat).call(question)
    ranked = Roman::Rag::Reranker.new(chat: @chat).call(question, retrieval.candidates, intent: retrieval.analysis.intent)
    Roman::Rag::ContextBuilder.new(retrieval, ranked).call
  end

  test "question globale : synopsis, TOUS les résumés de chapitres dans l'ordre, itinéraire du graphe" do
    context = context_for("Raconte le voyage de Phileas Fogg dans l'ordre, de Londres à Suez.")
    assert_equal :global, context.profile
    assert context.synopsis
    summaries = Roman::Rag::Retriever.chapter_summaries(@graph.corpus_version).chapters
    assert_equal summaries.pluck(:id), context.summaries.map(&:id)
    assert context.itinerary.any?
    assert context.itinerary.all? { |s| Entity.find_by(name: s.label, graph_version: @graph)&.entity_type == "location" }
    assert context.itinerary.each_cons(2).none? { |a, b| a.label == b.label }, "pas d'étape répétée"
    assert_operator context.max_output_tokens, :>, RomanAi.config.retrieval.profiles.local.max_output_tokens
  end

  test "question locale : passages méso dans l'ordre du récit, sans synopsis" do
    context = context_for("Qui est Passepartout ?")
    assert_equal :local, context.profile
    assert_nil context.synopsis
    assert_operator context.passages.size, :<=, RomanAi.config.retrieval.profiles.local.passages
    starts = context.passages.map { |chunk, _| chunk.start_char }
    assert_equal starts.sort, starts
    assert context.passages.all? { |chunk, _| chunk.level == "meso" }
    assert context.macro_summaries.any?, "résumés d'épisodes pour le contexte intermédiaire"
    assert context.macro_summaries.all? { |m| m.level == "macro" }
  end

  test "question causale : la meilleure unité est élargie au passage macro" do
    context = context_for("Pourquoi Passepartout accompagne-t-il Phileas Fogg ?")
    assert_equal :causal, context.profile
    assert context.passages.any? { |chunk, _| chunk.level == "macro" }
    macro_ids = context.passages.select { |c, _| c.level == "macro" }.map { |c, _| c.id }
    assert context.passages.none? { |c, _| c.level == "meso" && macro_ids.include?(c.parent_id) }, "pas de doublon méso/macro"
    assert context.macro_summaries.none? { |m| macro_ids.include?(m.chunk_id) }, "macro déjà donné en entier : pas son résumé"
  end

  test "deux personnages cités : chronologie de leur relation tirée du graphe" do
    context = context_for("Comment la relation entre Phileas Fogg et Passepartout évolue-t-elle ?")
    assert context.timeline.any?
    assert context.timeline.all? { |s| s.label.include?("Passepartout") && s.label.include?("Phileas Fogg") }
    assert_equal context.timeline.map(&:position).sort, context.timeline.map(&:position)
  end
end
