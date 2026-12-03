require "test_helper"

# F6 : alias normalisés, ambiguïté, plus longue correspondance, désambiguïsation.
class Roman::AliasesTest < ActiveSupport::TestCase
  setup do
    @graph = building_graph!(sealed_corpus!)
    @phileas = Entity.create!(graph_version: @graph, name: "Phileas Fogg", entity_type: "character")
    @brother = Entity.create!(graph_version: @graph, name: "John Fogg", entity_type: "character")
    EntityAlias.create!(graph_version: @graph, entity: @phileas, normalized_alias: "fogg", mention_count: 40, is_ambiguous: true)
    EntityAlias.create!(graph_version: @graph, entity: @brother, normalized_alias: "fogg", mention_count: 2, is_ambiguous: true)
  end

  test "le même alias peut désigner deux entités, mais pas deux fois la même" do
    assert_equal 2, EntityAlias.where(graph_version: @graph, normalized_alias: "fogg").count
    assert_db_rejects(/index_entity_aliases_uniqueness/) do
      EntityAlias.create!(graph_version: @graph, entity: @phileas, normalized_alias: "fogg")
    end
  end

  test "un alias non normalisé est refusé par PostgreSQL" do
    ["Fogg", "fogg  phileas", "fogg!", "réforme"].each do |bad|
      assert_db_rejects(/entity_aliases_normalized_format/) do
        EntityAlias.create!(graph_version: @graph, entity: @phileas, normalized_alias: bad)
      end
    end
  end

  test "le nom normalisé est enregistré comme alias à la création de l'entité" do
    assert EntityAlias.exists?(entity: @phileas, normalized_alias: "phileas fogg", origin: "name")
  end

  test "plus longue correspondance d'abord : « Phileas Fogg » ne produit pas aussi « Fogg »" do
    matches = Roman::AliasResolver.new(@graph).resolve("Qui est Phileas Fogg ?")
    assert_equal [["phileas fogg", @phileas.id, false]], matches.map { |m| [m.normalized_alias, m.entity_id, m.ambiguous] }
  end

  test "alias ambigu : l'entité la plus mentionnée est retenue, les candidates sont tracées" do
    match = Roman::AliasResolver.new(@graph).resolve("Que fait Mr. Fogg à Suez ?").first
    assert_equal "fogg", match.normalized_alias
    assert_equal @phileas.id, match.entity_id
    assert match.ambiguous
    assert_equal [@phileas.id, @brother.id].sort, match.candidate_entity_ids
  end

  test "alias ambigu à égalité : l'entité déjà citée dans la conversation l'emporte" do
    EntityAlias.where(normalized_alias: "fogg").each { |a| a.update!(mention_count: 5) }
    match = Roman::AliasResolver.new(@graph, preferred_entity_ids: [@brother.id]).resolve("fogg").first
    assert_equal @brother.id, match.entity_id
  end

  test "normalisation partagée : accents, apostrophes, ponctuation" do
    assert_equal "mr fogg d aouda au reforme club", Roman::TextNormalizer.normalize("Mr. Fogg, d’Aouda au Réforme-Club")
  end
end
