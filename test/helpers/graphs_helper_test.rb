require "test_helper"

# « Mon exploration » : une seule progression, en % des quatre dimensions cumulées
class GraphsHelperTest < ActionView::TestCase
  def stats(done, total)
    { characters_visited: done[0], entities_visited: done[1], relations_traversed: done[2], chapters_touched: done[3],
      characters_total: total[0], entities_total: total[1], relations_total: total[2], chapters_total: total[3] }
  end

  test "somme de ce qui est exploré sur la somme de ce qu'il y a à explorer" do
    assert_equal "25", exploration_progress(stats([5, 20, 10, 5], [20, 80, 40, 20]))
  end

  test "rien d'exploré : 0 ; à peine commencé : moins de 1" do
    assert_equal "0", exploration_progress(stats([0, 0, 0, 0], [83, 523, 507, 37]))
    assert_equal "< 1", exploration_progress(stats([1, 1, 0, 0], [83, 523, 507, 37]))
    assert_equal "0", exploration_progress(stats([0, 0, 0, 0], [0, 0, 0, 0]))
  end

  test "alias : noms courts seulement, sans doublon ni le nom de l'entité" do
    entity = { name: "Fix", aliases: [{ alias: "Fix" }, { alias: "monsieur Fix" }, { alias: "Monsieur Fix" },
                                      { alias: "Enfin, dit Fix en voyant Passepartout anéanti" }, { alias: "L'agent Fix" },
                                      { alias: "un Français nommé Fix", mentions: 1 }] }
    assert_equal ["monsieur Fix", "L'agent Fix"], entity_aliases(entity)
  end
end
