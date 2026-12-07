require "test_helper"

# Consolidation v2 : les alias erronés du LLM ne doivent jamais fusionner deux personnages.
class Roman::ConsolidatorTest < ActiveSupport::TestCase
  setup do
    @corpus = sealed_corpus! # « Phileas Fogg habitait Saville-row. » « Passepartout entra au service de Fogg. » « Ils partirent pour Suez. »
    @graph = building_graph!(@corpus)
    @micros = @corpus.chunks.micro.order(:position).to_a
  end

  def mention(chunk, surface)
    start = chunk.content.index(surface)
    { "surface" => surface, "start" => start, "end" => start + surface.length }
  end

  def entity(chunk, name, type, surfaces)
    { "name" => name, "type" => type, "aliases" => surfaces, "description" => "",
      "mentions" => surfaces.select { |s| chunk.content.include?(s) }.map { |s| mention(chunk, s) } }
  end

  def extraction!(chunk, entities, relations = [])
    call = LlmCall.create!(corpus_version: @corpus, pipeline_run: @graph.pipeline_run, purpose: "kg_extraction",
                           provider: "openai", model: "gpt-4o-mini", request_sha256: SecureRandom.hex(32))
    call.succeed!(response: "{}", input_tokens: 1, output_tokens: 1, cost_usd: 0)
    ChunkExtraction.create!(graph_version: @graph, chunk: chunk, llm_call: call, status: "succeeded",
                            result: { "entities" => entities, "relations" => relations, "rejections" => [] })
  end

  test "un alias erroné (« Fogg » donné à Passepartout) ne fusionne pas les personnages" do
    c0, c1, c2 = @micros
    extraction!(c0, [entity(c0, "Phileas Fogg", "character", ["Phileas Fogg"]),
                     entity(c0, "Saville-row", "location", ["Saville-row"])])
    quote = { "text" => c1.content, "start" => 0, "end" => c1.content.length }
    extraction!(c1, [entity(c1, "Passepartout", "character", %w[Passepartout Fogg]),
                     entity(c1, "Fogg", "character", ["Fogg"])],
                [{ "subject" => "Passepartout", "predicate" => "accompagne", "object" => "Fogg", "quote" => quote,
                   "assertion_type" => "explicit", "quality_score" => 80, "confidence" => 70 }])
    extraction!(c2, [entity(c2, "Suez", "location", %w[Suez Ils])])

    Roman::KnowledgeGraph::Consolidator.call(@graph)

    assert_equal ["Passepartout", "Phileas Fogg", "Saville-row", "Suez"], @graph.entities.order(:name).pluck(:name)
    fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    passepartout = @graph.entities.find_by!(name: "Passepartout")
    assert_equal %w[Fogg Phileas\ Fogg], EntityMention.where(entity: fogg).pluck(:surface_text).sort
    assert_equal ["Passepartout"], EntityMention.where(entity: passepartout).pluck(:surface_text)
    assert_not_includes passepartout.entity_aliases.pluck(:normalized_alias), "fogg"
    assert_not_includes @graph.entity_aliases.pluck(:normalized_alias), "ils"
    relation = @graph.relations.sole
    assert_equal [passepartout, fogg], [relation.subject_entity, relation.object_entity]
  end

  test "titres ignorés : « Mr. Fogg », « sieur Fogg » et « Fogg » rejoignent « Phileas Fogg »" do
    c0, c1, = @micros
    extraction!(c0, [entity(c0, "Phileas Fogg", "character", ["Phileas Fogg"])])
    fogg = [mention(c1, "Fogg")]
    extraction!(c1, %w[Fogg Mr.\ Fogg sieur\ Fogg].map do |name|
      { "name" => name, "type" => "character", "aliases" => [], "description" => "", "mentions" => fogg }
    end)
    Roman::KnowledgeGraph::Consolidator.call(@graph)
    assert_equal ["Phileas Fogg"], @graph.entities.pluck(:name)
  end

  test "inclusion ambiguë : « Fogg » n'est pas fusionné s'il peut désigner deux entités" do
    c0, c1, = @micros
    extraction!(c0, [entity(c0, "Phileas Fogg", "character", ["Phileas Fogg"])])
    extraction!(c1, [entity(c1, "Fogg", "character", ["Fogg"]),
                     { "name" => "Helen Fogg", "type" => "character", "aliases" => ["Fogg"], "description" => "",
                       "mentions" => [mention(c1, "Fogg")] }])
    Roman::KnowledgeGraph::Consolidator.call(@graph)
    assert_equal 3, @graph.entities.count
  end

  # Cas Fondation : « Seldon » ⊂ « Hari Seldon » (39 occurrences) et « Cassandre Seldon » (1).
  def fogg_family!(phileas_occurrences)
    c0, c1, = @micros
    phileas = { "name" => "Phileas Fogg", "type" => "character", "aliases" => [], "description" => "",
                "mentions" => [mention(c0, "Phileas Fogg")] }
    extraction!(c0, Array.new(phileas_occurrences, phileas))
    extraction!(c1, [entity(c1, "Fogg", "character", ["Fogg"]),
                     { "name" => "Helen Fogg", "type" => "character", "aliases" => [], "description" => "",
                       "mentions" => [mention(c1, "Fogg")] }])
    Roman::KnowledgeGraph::Consolidator.call(@graph)
  end

  test "inclusion ambiguë avec porteur dominant : « Fogg » rejoint le nom 5 fois plus cité" do
    fogg_family!(5)
    assert_equal ["Helen Fogg", "Phileas Fogg"], @graph.entities.order(:name).pluck(:name)
    phileas = @graph.entities.find_by!(name: "Phileas Fogg")
    assert_includes EntityMention.where(entity: phileas).pluck(:surface_text), "Fogg"
  end

  test "nom canonique : la forme complète bien attestée l'emporte sur la forme courte plus fréquente" do
    c0, c1, = @micros
    full = { "name" => "Phileas Fogg", "type" => "character", "aliases" => [], "description" => "",
             "mentions" => [mention(c0, "Phileas Fogg")] }
    short = { "name" => "Fogg", "type" => "character", "aliases" => [], "description" => "",
              "mentions" => [mention(c1, "Fogg")] }
    extraction!(c0, Array.new(3, full))
    extraction!(c1, Array.new(6, short))
    Roman::KnowledgeGraph::Consolidator.call(@graph)
    assert_equal ["Phileas Fogg"], @graph.entities.pluck(:name)
  end

  test "inclusion ambiguë sans dominance nette : pas de fusion" do
    fogg_family!(4)
    assert_equal ["Fogg", "Helen Fogg", "Phileas Fogg"], @graph.entities.order(:name).pluck(:name)
  end
end
