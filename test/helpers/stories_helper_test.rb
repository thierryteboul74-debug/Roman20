require "test_helper"

class StoriesHelperTest < ActionView::TestCase
  test "chapeau, paragraphes de quelques phrases, intertitre, et noms mis en valeur une fois" do
    text = "Hari Seldon arrive. Il parle. Seldon répond. Gaal écoute. Tout change.\n\nDénouement : La Fondation naît."
    html = Nokogiri::HTML.fragment(story_prose(text, names: ["Hari Seldon", "Seldon", "Gaal"]))

    assert_equal "Hari Seldon arrive.", html.at_css("p.story-prose__lead").text
    assert_equal ["Il parle. Seldon répond. Gaal écoute.", "Tout change.", "La Fondation naît."],
                 html.css("p:not(.story-prose__lead)").map(&:text)
    assert_equal "Dénouement", html.at_css("h3.story-prose__heading").text
    assert_equal ["Hari Seldon", "Gaal"], html.css("strong.story-prose__name").map(&:text)
  end

  test "le texte est échappé ; le premier bloc ne devient jamais un intertitre" do
    html = Nokogiri::HTML.fragment(story_prose("Résumé : <b>Fogg</b> part.", names: ["Fogg"]))
    assert_empty html.css("h3, b")
    assert_includes html.text, "<b>Fogg</b>"
  end

  test "lieux dans l'ordre, sans doublon consécutif, avec ce qui s'y passe" do
    summary = CorpusSummary.new(structured: {
      "places_in_order" => ["Londres", "londres", "Suez"],
      "events" => [{ "place" => "Londres", "description" => "Le pari" }, { "place" => "Suez", "description" => "Fix guette" }]
    })
    assert_equal [{ name: "Londres", events: ["Le pari"] }, { name: "Suez", events: ["Fix guette"] }], story_places(summary)
  end
end
