require "test_helper"

# Extraction du graphe : validation littérale, reprise, abandon après 3 échecs.
class Roman::ExtractionTest < ActiveSupport::TestCase
  setup do
    @corpus = sealed_corpus!
    @graph = building_graph!(@corpus)
    @codes = Predicate.active.pluck(:code)
  end

  test "validateur : seules les formes et citations présentes dans le texte sont gardées" do
    chunk = @corpus.chunks.micro.order(:position).second # « Passepartout entra au service de Fogg. »
    result = Roman::KnowledgeGraph::ExtractionValidator.new(chunk, @codes).call(
      "entities" => [
        { "name" => "Passepartout", "type" => "character", "aliases" => [], "mentions" => ["Passepartout"], "description" => "" },
        { "name" => "Phileas Fogg", "type" => "character", "aliases" => ["Fogg"], "mentions" => [], "description" => "" },
        { "name" => "Aouda", "type" => "character", "aliases" => [], "mentions" => ["Aouda"], "description" => "" }
      ],
      "relations" => [
        { "subject" => "Passepartout", "predicate" => "emploie", "object" => "Phileas Fogg",
          "quote" => "entra au service de Fogg", "assertion_type" => "explicit", "quality_score" => 150, "confidence" => 70 },
        { "subject" => "Passepartout", "predicate" => "aime", "object" => "Phileas Fogg", "quote" => "x" },
        { "subject" => "Passepartout", "predicate" => "aide", "object" => "Phileas Fogg", "quote" => "texte absent" }
      ]
    )
    assert_equal ["Passepartout", "Phileas Fogg"], result["entities"].map { |e| e["name"] }
    fogg = result["entities"].last["mentions"].first
    assert_equal "Fogg", chunk.content[fogg["start"]...fogg["end"]]
    relation = result["relations"].sole
    assert_equal "entra au service de Fogg", chunk.content[relation["quote"]["start"]...relation["quote"]["end"]]
    assert_equal 100, relation["quality_score"]
    assert_equal %w[entity_not_found_in_text unknown_predicate quote_not_found_in_text],
                 result["rejections"].map { |r| r["reason"] }
  end

  test "validateur : tolère les apostrophes typographiques dans les citations" do
    chunk = Chunk.new(content: "Passepartout s’écria : Fogg !")
    result = Roman::KnowledgeGraph::ExtractionValidator.new(chunk, @codes).call(
      "entities" => [{ "name" => "Passepartout", "type" => "character", "aliases" => [], "mentions" => [], "description" => "" },
                     { "name" => "Fogg", "type" => "character", "aliases" => [], "mentions" => [], "description" => "" }],
      "relations" => [{ "subject" => "Passepartout", "predicate" => "aide", "object" => "Fogg",
                        "quote" => "Passepartout s'écria : Fogg", "assertion_type" => "explicit" }]
    )
    assert_equal "Passepartout s’écria : Fogg", result["relations"].sole["quote"]["text"]
  end

  test "essai partiel (limit), puis reprise sans repayer les chunks déjà traités" do
    assert_equal 2, Roman::KnowledgeGraph::Extractor.call(@graph, limit: 1)
    assert_equal 1, @fake_ai.calls[:extraction]
    assert_equal 0, Roman::KnowledgeGraph::Extractor.call(@graph)
    assert_equal 3, @fake_ai.calls[:extraction]
    assert_equal 3, @graph.chunk_extractions.where(status: "succeeded").count
    assert @graph.chunk_extractions.all? { |e| e.llm_call&.status == "succeeded" }
  end

  test "échecs répétés : 3 tentatives puis « skipped » avec le motif, sans bloquer les autres chunks" do
    install_fake_ai!(fail_on: ->(prompt) { prompt.include?("Suez") })
    3.times { Roman::KnowledgeGraph::Extractor.call(@graph) }
    assert_equal 0, Roman::KnowledgeGraph::Extractor.call(@graph)
    skipped = @graph.chunk_extractions.find_by!(status: "skipped")
    assert_equal 3, skipped.attempts
    assert_match "TimeoutError", skipped.error_message
    assert_equal 2, @graph.chunk_extractions.where(status: "succeeded").count
    assert_equal 3, AiSpendEntry.where(status: "unknown", purpose: "kg_extraction").count
  end

  test "extraction restée « processing » (interruption) : remise en attente puis traitée" do
    Roman::KnowledgeGraph::Extractor.call(@graph, limit: 0)
    @graph.chunk_extractions.first.update!(status: "processing", attempts: 1)
    assert_equal 0, Roman::KnowledgeGraph::Extractor.call(@graph)
    assert_equal 3, @graph.chunk_extractions.where(status: "succeeded").count
  end

  test "erreur de compte (crédit épuisé) : arrêt immédiat, aucune tentative consommée" do
    payment_error = Class.new(StandardError) { def self.name = "RubyLLM::PaymentRequiredError" }
    client = @fake_ai
    client.define_singleton_method(:complete_json) { |**| raise payment_error, "credit balance is too low" }
    assert_raises(Roman::KnowledgeGraph::Extractor::AccountError) { Roman::KnowledgeGraph::Extractor.call(@graph) }
    assert_equal 3, @graph.chunk_extractions.where(status: "pending", attempts: 0).count
    assert_equal 0, AiSpendEntry.where(status: %w[reserved unknown]).count
  end

  test "validateur : tolère retours à la ligne et majuscules, en gardant le texte réel du chunk" do
    chunk = Chunk.new(content: "I DANS LEQUEL PHILEAS FOGG ET PASSEPARTOUT\nS’ACCEPTENT RÉCIPROQUEMENT")
    result = Roman::KnowledgeGraph::ExtractionValidator.new(chunk, @codes).call(
      "entities" => [{ "name" => "Phileas Fogg", "type" => "character", "aliases" => [], "mentions" => [], "description" => "" },
                     { "name" => "Passepartout", "type" => "character", "aliases" => [], "mentions" => [], "description" => "" }],
      "relations" => [{ "subject" => "Phileas Fogg", "predicate" => "rencontre", "object" => "Passepartout",
                        "quote" => "PHILEAS FOGG ET PASSEPARTOUT S'ACCEPTENT", "assertion_type" => "explicit" }]
    )
    assert_equal %w[PASSEPARTOUT], result["entities"].last["mentions"].map { |m| m["surface"] }
    quote = result["relations"].sole["quote"]
    assert_equal "PHILEAS FOGG ET PASSEPARTOUT\nS’ACCEPTENT", quote["text"]
    assert_equal quote["text"], chunk.content[quote["start"]...quote["end"]]
  end
end
