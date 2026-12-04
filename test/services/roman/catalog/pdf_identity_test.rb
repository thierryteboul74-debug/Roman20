require "test_helper"

# Identité provisoire lue dans le PDF : page de titre, métadonnées et nom de fichier croisés.
class Roman::Catalog::PdfIdentityTest < ActiveSupport::TestCase
  def pdf_with_title_page(lines)
    path = Rails.root.join("tmp/identity_#{SecureRandom.hex(4)}.pdf").to_s
    @paths = [*@paths, path]
    TinyPdf.write(path, [lines, ["Table des matières", "I Le terrier du lapin ........ 3"],
                         ["I", "Le terrier du lapin", *RomanAiTestHelper::PAGE]])
  end

  teardown { Array(@paths).each { |p| File.delete(p) if File.exist?(p) } }

  test "titre sur deux lignes de la page de titre, confirmé par le nom du fichier malgré ses fautes" do
    path = pdf_with_title_page(["Lewis Carroll", "ALICE AU PAYS", "DES MERVEILLES", "(1865)"])
    identity = Roman::Catalog::PdfIdentity.read(path, filename: "_OceanofPDF.com_Alice_au_pays_des_merveilles_French_Edition.pdf")

    assert_equal "Alice au pays des merveilles", identity.title
    assert_equal "pdf_title_page", identity.candidates.first["source"]
    assert_equal 3, identity.pages
    assert_equal "fre", identity.language
    assert_includes identity.title_page_text, "ALICE AU PAYS"
    refute_includes identity.title_page_text, "Table des matières"
    assert identity.candidates.size <= Roman::Catalog::PdfIdentity::MAX_CANDIDATES
  end

  test "sans page de titre exploitable : le nom du fichier sert de dernier recours" do
    identity = Roman::Catalog::PdfIdentity.read(tiny_pdf_path, filename: "le_tour_du_monde.pdf")
    assert_equal "le tour du monde", identity.title
    assert_equal "filename", identity.candidates.first["source"]
    assert_nil identity.author
  end

  test "PDF illisible" do
    path = Rails.root.join("tmp/broken_#{SecureRandom.hex(4)}.pdf").to_s
    @paths = [path]
    File.write(path, "pas un pdf")
    assert_raises(Roman::Catalog::PdfIdentity::Unreadable) { Roman::Catalog::PdfIdentity.read(path) }
  end
end
