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

  test "libellé court d'une partie sur la frise, dans les mots du livre" do
    {
      "PREMIERE PARTIE LES PSYCHOHISTORIENS" => "Partie 1",
      "QUATRIÈME PARTIE LES MARCHANDS" => "Partie 4",
      "TROISIÈME PARTIE — L’EMPIRE DU CHAOS" => "Partie 3",
      "LIVRE III" => "Livre III",
      "LIVRE II — CHAPITRE PREMIER NOMBREUSES RENCONTRES" => "Livre II",
      "Part 2 – Proper Gauge" => "Part 2",
      "Section 4" => "Section 4",
      "I. La Révolution cognitive" => "Partie I",
      "Les années d'apprentissage" => "Les années d'apprentissage"
    }.each { |title, expected| assert_equal expected, strip_part_label(title), title }
  end
end
