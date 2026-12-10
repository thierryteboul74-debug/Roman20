require "test_helper"

# Signets du PDF : lecture (titres UTF-16, destinations directes ou par action GoTo, hiérarchie) et
# utilisation par le pipeline d'ingestion quand ils donnent le meilleur découpage.
class PdfOutlineTest < ActiveSupport::TestCase
  PROSE = Array.new(6, "Passepartout regardait la mer et pensait au pari de son maître, sans rien dire.")

  setup do
    @paths = []
  end

  teardown do
    @paths.each { |path| FileUtils.rm_f(path) }
  end

  def pdf(pages, outline: [])
    path = Rails.root.join("tmp/outline_test_#{SecureRandom.hex(4)}.pdf").to_s
    @paths << path
    TinyPdf.write(path, pages, outline: outline)
  end

  test "lit les signets : titres accentués, pages de destination, profondeur et nombre d'enfants" do
    path = pdf([["Couverture"], ["PREMIÈRE PARTIE"], ["I", *PROSE], ["II", *PROSE]],
               outline: [{ title: "Couverture", page: 1 },
                         { title: "PREMIÈRE PARTIE", page: 2, action: true,
                           children: [{ title: "I Où Passepartout s’engage", page: 3 }, { title: "II", page: 4 }] }])

    entries = RomanPipeline::PdfOutline.read(path)

    assert_equal ["Couverture", "PREMIÈRE PARTIE", "I Où Passepartout s’engage", "II"], entries.map(&:title)
    assert_equal [1, 2, 3, 4], entries.map(&:page)
    assert_equal [0, 0, 1, 1], entries.map(&:depth)
    assert_equal [0, 2, 0, 0], entries.map(&:children)
  end

  test "sans signets ou fichier illisible : sommaire vide, sans erreur" do
    assert_empty RomanPipeline::PdfOutline.read(pdf([["Une page", *PROSE]]))

    broken = Rails.root.join("tmp/outline_test_broken_#{SecureRandom.hex(4)}.pdf").to_s
    @paths << broken
    File.write(broken, "pas un PDF")
    assert_empty RomanPipeline::PdfOutline.read(broken)
  end

  test "le pipeline retient les signets quand ils structurent le livre, même sans titres reconnaissables dans le texte" do
    # Aucun titre dans le texte (comme Prime Time) : seuls les signets donnent les chapitres.
    pages = [["PRIME TIME"], PROSE, PROSE, PROSE, PROSE]
    outline = [{ title: "Titre", page: 1 }, { title: "Prologue", page: 2 }, { title: "Chapitre 1", page: 3 },
               { title: "Chapitre 2", page: 4 }, { title: "Épilogue", page: 5 }]

    document = RomanPipeline::DocumentPipeline.build(pdf(pages, outline: outline))

    assert_equal "outline", document[:structure_source]
    assert_equal ["Début de l'œuvre", "Prologue", "Chapitre 1", "Chapitre 2", "Épilogue"],
                 document[:sections].map { |s| s[:title] }
    assert_equal [3, 3], document[:sections][2].values_at(:page_start, :page_end)
  end

  test "sans signets, le pipeline découpe d'après le texte" do
    document = RomanPipeline::DocumentPipeline.build(pdf([["I", "", *PROSE], ["II", "", *PROSE]]))

    assert_equal "text", document[:structure_source]
    assert_equal %w[I II], document[:sections].map { |s| s[:title] }
  end
end
