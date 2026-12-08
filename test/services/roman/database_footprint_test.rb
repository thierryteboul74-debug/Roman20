require "test_helper"

# Volume de la base (page Transferts) : taille réelle, et estimation par livre de ce qui est en service ou remplacé.
class Roman::DatabaseFootprintTest < ActiveSupport::TestCase
  test "un livre traité est en service ; un corpus sans graphe actif compte comme remplacé" do
    served = roman_book!
    Roman::Pipeline.process!(book: served, pdf_path: tiny_pdf_path)
    abandoned = roman_book!
    sealed_corpus!(abandoned)

    footprint = Roman::DatabaseFootprint.call
    line = footprint.line_for(served)
    assert line.served_bytes.positive?
    assert_equal 0, line.superseded_bytes
    other = footprint.line_for(abandoned)
    assert_equal 0, other.served_bytes
    assert other.superseded_bytes.positive?

    assert footprint.database_bytes.positive?
    assert_equal 1024 * 1024 * 1024, footprint.cap_bytes
    assert_operator footprint.superseded_bytes, :>=, other.superseded_bytes
  end
end
