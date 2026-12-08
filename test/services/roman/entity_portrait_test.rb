require "test_helper"

# Ouverture de la fiche d'une entité : rôle et phrase tirés des résumés du livre, sans appel IA.
class Roman::EntityPortraitTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
    @user = User.create!(email: "portrait-#{SecureRandom.hex(3)}@example.com", password: "password123")
  end

  def portrait(name, reading_limit: nil)
    entity = Roman::GraphExplorer.new(@graph, user: @user).entity(@graph.entities.find_by!(name: name).id)[:entity]
    Roman::EntityPortrait.new(@graph, entity, reading_limit: reading_limit).call
  end

  test "découpage en phrases : pas de coupure après une civilité (Mr., Mrs., M.)" do
    text = "Dans ce chapitre, Fix propose une partie de whist avec le soutien de Mrs. Aouda et de Passepartout. " \
           "M. Fix attend ensuite sur le quai l'arrivée du train de Mr. Fogg !"
    assert_equal ["Fix propose une partie de whist avec le soutien de Mrs. Aouda et de Passepartout.",
                  "M. Fix attend ensuite sur le quai l'arrivée du train de Mr. Fogg !"], Roman::EntityPortrait.sentences(text)
  end

  test "personnage du synopsis : son rôle et son évolution, sans appel IA" do
    calls = @fake_ai.calls.size
    assert_equal({ role: "héros", text: "s'ouvre aux autres", chapter: nil }, portrait("Phileas Fogg"))
    assert_equal calls, @fake_ai.calls.size
  end

  test "marque-page : pas d'évolution (elle raconte la fin), ni de résumé au-delà du chapitre lu" do
    first = @graph.corpus_version.chapters.minimum(:position)
    result = portrait("Phileas Fogg", reading_limit: first)
    assert_equal "héros", result[:role]
    assert_not_equal "s'ouvre aux autres", result[:text]
    chapters = @graph.corpus_version.chapters.where(position: ..first).pluck(:title)
    assert result[:chapter].nil? || chapters.include?(result[:chapter])
  end

  test "autre entité : une phrase d'un résumé de chapitre qui la nomme" do
    entity = @graph.entities.where.not(entity_type: "character").find do |e|
      Roman::Rag::Retriever.chapter_summaries(@graph.corpus_version).chapters.any? { |s| s.content.include?(e.name) }
    end
    skip "aucune entité nommée dans les résumés de test" unless entity
    result = portrait(entity.name)
    assert_nil result[:role]
    assert_includes Roman::TextNormalizer.normalize(result[:text]), Roman::TextNormalizer.normalize(entity.name)
  end
end
