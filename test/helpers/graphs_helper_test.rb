require "test_helper"

# Roman 2.0 : tests des helpers du graphe et des fiches d'entités.
class GraphsHelperTest < ActionView::TestCase
  test "alias : noms courts seulement, sans doublon ni le nom de l'entité" do
    entity = {
      name: "Fix",
      aliases: [
        { alias: "Fix" },
        { alias: "monsieur Fix" },
        { alias: "Monsieur Fix" },
        { alias: "Enfin, dit Fix en voyant Passepartout anéanti" },
        { alias: "L'agent Fix" },
        { alias: "un Français nommé Fix", mentions: 1 }
      ]
    }

    assert_equal ["monsieur Fix", "L'agent Fix"], entity_aliases(entity)
  end
end
