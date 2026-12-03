require "test_helper"
require Rails.root.join("lib/roman_pipeline/text_cleaner").to_s

# Nettoyage /4 : les filigranes de site (ligne réduite à un domaine, répétée sur plusieurs pages) disparaissent.
class TextCleanerTest < ActiveSupport::TestCase
  def pages(*texts) = texts.each_with_index.map { |text, i| { page: i + 1, text: text } }

  test "un filigrane répété est retiré partout, même en fin de page ou seul sur sa page" do
    cleaned = RomanPipeline::TextCleaner.clean_pages(pages(
      "Alice commençait à se sentir lasse.\n  OceanofPDF.com", "OceanofPDF.com\nLe Lapin Blanc passa en courant.\n12",
      "OceanofPDF.com", "Elle but la potion.\nOceanofPDF.com"
    ))
    texts = cleaned.map { |p| p[:text] }
    assert(texts.none? { |t| t.include?("OceanofPDF") })
    assert_equal "Alice commençait à se sentir lasse.", texts[0]
    assert_equal "Le Lapin Blanc passa en courant.", texts[1] # le numéro de page reste retiré
    assert_equal "", texts[2]
  end

  test "un domaine cité dans une phrase, ou présent sur moins de 3 pages, est conservé" do
    cleaned = RomanPipeline::TextCleaner.clean_pages(pages(
      "Il consulta exemple.com dans le texte.", "exemple.org", "exemple.org", "Fin."
    ))
    assert_includes cleaned[0][:text], "exemple.com"
    assert_equal "exemple.org", cleaned[1][:text]
  end

  test "la version du nettoyage change (les corpus nettoyés avant restent identifiables)" do
    assert_equal "conservative-page-cleaning/4", RomanPipeline::TextCleaner::VERSION
  end
end
