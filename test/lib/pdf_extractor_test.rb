require "test_helper"

# Extraction /3 : regroupement des runs par proximité verticale (< 2 pt) pour éviter de isoler un mot/chiffre.
class PdfExtractorTest < ActiveSupport::TestCase
  Run = Struct.new(:y, :x, :endx, :font_size, :text, keyword_init: true)
  Page = Struct.new(:runs, keyword_init: true)

  test "un léger décalage vertical (< 1 pt) ne coupe pas un mot ou un nombre sur sa propre ligne" do
    runs = [
      Run.new(y: 700.2, x: 50, endx: 200, font_size: 11, text: "professeur à l’université A &"),
      Run.new(y: 699.8, x: 204, endx: 215, font_size: 11, text: "M"),
      Run.new(y: 700.1, x: 219, endx: 270, font_size: 11, text: "du Texas"),
      Run.new(y: 686.0, x: 50, endx: 160, font_size: 11, text: "ligne suivante.")
    ]
    text = RomanPipeline::PdfExtractor.extract_page_text(Page.new(runs: runs))
    assert_equal "professeur à l’université A & M du Texas\nligne suivante.", text
  end

  test "la version de l'extraction est pdf-reader-positioned-lines/3" do
    assert_equal "pdf-reader-positioned-lines/3", RomanPipeline::PdfExtractor::VERSION
  end
end
