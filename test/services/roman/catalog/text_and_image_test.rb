require "test_helper"

class Roman::Catalog::TextAndImageTest < ActiveSupport::TestCase
  Text = Roman::Catalog::Text

  test "normalisation et similarité tolérantes (casse, accents, apostrophes)" do
    assert_equal "de l autre cote du miroir", Text.normalize("De l’autre CÔTÉ du miroir !")
    assert_equal 1.0, Text.similarity("DE L'AUTRE CÔTÉ DU MIROIR", "De l'autre coté du miroir")
    assert_operator Text.similarity("Le tour du monde en 80 jours", "Le tour du monde en quatre-vingts jours"), :<, 0.9
    assert_equal 0.0, Text.similarity("", "Alice")
  end

  test "titres et noms d'auteur mis en forme" do
    assert_equal "Le tour du monde en quatre-vingts jours", Text.display_title("LE TOUR DU MONDE EN QUATRE-VINGTS JOURS")
    assert_equal "Alice au pays des Merveilles", Text.display_title("Alice au pays des Merveilles")
    assert_equal "J.R.R. Tolkien", Text.display_name("Tolkien, J.R.R.")
    assert_equal "Pierre Boglioni", Text.display_name("Boglioni, Pierre, 1937-")
    assert_equal "Jules Verne", Text.display_name("JULES VERNE")
    assert_equal ["Antoine de", "Saint-Exupéry"], Text.split_name("Antoine de Saint-Exupéry")
  end

  test "langue dominante d'un extrait" do
    assert_equal "fre", Text.language("Il était une fois une petite fille qui se promenait dans la forêt avec le loup et les fleurs.")
    assert_equal "eng", Text.language("Once upon a time the girl was walking in the woods with the wolf and the flowers, and she had a hat.")
    assert_nil Text.language("Alice")
  end

  test "dimensions réelles lues dans les octets d'une image" do
    jpeg = Roman::Catalog::ImageInfo.read(FakeCatalogHttp.jpeg(351, 500))
    assert_equal ["jpeg", 351, 500], [jpeg.format, jpeg.width, jpeg.height]

    png = "\x89PNG\r\n\x1A\n".b + [13].pack("N") + "IHDR" + [640, 960].pack("NN") + "\x08\x02\x00\x00\x00".b
    assert_equal [640, 960], Roman::Catalog::ImageInfo.read(png).to_h.values_at(:width, :height)

    gif = "GIF89a".b + [120, 180].pack("vv")
    assert_equal [120, 180], Roman::Catalog::ImageInfo.read(gif).to_h.values_at(:width, :height)

    assert_nil Roman::Catalog::ImageInfo.read("<!DOCTYPE html><html>")
  end
end
