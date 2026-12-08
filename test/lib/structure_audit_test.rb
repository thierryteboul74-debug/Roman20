require "test_helper"

# Qualité du découpage structurel : cas réels observés dans les logs du pipeline (Wool, Prime Time,
# Fondation, Sapiens) reproduits sous forme de sections synthétiques.
class StructureAuditTest < ActiveSupport::TestCase
  Audit = RomanPipeline::StructureAudit

  def chapter(title, chars, kind: "chapter", parent_index: nil)
    { title: title, kind: kind, chars: chars, parent_index: parent_index, preamble: title == Chapter::PREAMBLE_TITLE }
  end

  test "un livre bien découpé est fiable, sans anomalie" do
    sections = [chapter(Chapter::PREAMBLE_TITLE, 120)] + (1..20).map { |n| chapter("Chapitre #{n}", 12_000) }
    result = Audit.call(sections)

    assert_equal 100, result.score
    assert result.good?
    assert_empty result.anomalies
    assert_empty result.flagged
  end

  test "le paratexte d'édition (notice, copyright, sommaire) n'est ni une section vide ni une entrée de sommaire" do
    paratext = ["À propos de cette édition électronique", "Copyright", "Table des matières"]
                 .map { |title| chapter(title, 120).merge(paratext: true) }
    sections = [chapter(Chapter::PREAMBLE_TITLE, 120)] + (1..20).map { |n| chapter("Chapitre #{n}", 12_000) } + paratext
    result = Audit.call(sections)

    assert_equal 100, result.score
    assert_equal 0, result.stub_count
    assert_equal 20, result.leaf_count
  end

  test "Wool : le sommaire découpé en chapitres puis les vrais chapitres numérotés sont défaillants" do
    toc = [chapter("Contents", 82)] + (1..82).map { |n| chapter("Chapter #{n}", 11) }
    body = (1..82).map { |n| chapter(n.to_s, 10_000) } + [chapter("Epilogue", 6_500)]
    result = Audit.call(toc + body)

    assert result.poor?
    codes = result.anomalies.map(&:code)
    assert_includes codes, :toc_as_chapters
    assert_includes codes, :numbering_restart
    assert_equal 83, result.anomalies.find { |a| a.code == :toc_as_chapters }.sections.size
    assert_equal "entrée du sommaire", result.reason_for(1)
    assert_nil result.reason_for(100), "un vrai chapitre n'est pas signalé"
    assert_equal 83, result.stub_count
  end

  test "Prime Time : titres du corps non reconnus, une section avale le livre" do
    sections = [chapter(Chapter::PREAMBLE_TITLE, 650), chapter("TABLE DES MATIÈRES", 36)] +
               (1..30).map { |n| chapter("Chapitre #{n}", 11) } +
               [chapter("Prologue", 817_000), chapter("Épilogue", 32_000)]
    result = Audit.call(sections)

    assert_equal 0, result.score
    dominant = result.anomalies.find { |a| a.code == :dominant_section }
    assert dominant
    assert_match "Prologue", dominant.message
  end

  test "parties typées comme des chapitres : la numérotation qui repart n'est pas un doublon" do
    sections = [chapter("PREMIERE PARTIE", 40)] + %w[I II III].map { |n| chapter(n, 9_000) } +
               [chapter("DEUXIEME PARTIE", 39)] + %w[I II].map { |n| chapter(n, 9_000) }
    result = Audit.call(sections)

    assert_equal [:part_as_chapter], result.anomalies.map(&:code)
    assert_equal "partie non reconnue", result.reason_for(0)
  end

  test "les parties reconnues remettent la numérotation à zéro" do
    part_one = (1..3).map { |n| chapter("Chapitre #{n}", 9_000, parent_index: 0) }
    part_two = (1..3).map { |n| chapter("Chapitre #{n}", 9_000, parent_index: 4) }
    sections = [chapter("PARTIE I", 30, kind: "part"), *part_one, chapter("PARTIE II", 30, kind: "part"), *part_two]

    assert_equal 100, Audit.call(sections).score
  end

  test "numéros romains de partie et arabes de chapitre forment des suites distinctes" do
    sections = [chapter("I. La Révolution cognitive", 5_000), chapter("1. Un animal insignifiant", 37_000),
                chapter("2. L’Arbre de la connaissance", 30_000), chapter("II. La Révolution agricole", 5_000),
                chapter("3. Une journée dans la vie", 30_000)]

    assert_empty Audit.call(sections).anomalies
  end

  test "une section vide isolée est une anomalie mineure" do
    sections = (1..10).map { |n| chapter("Chapitre #{n}", 10_000) }.insert(5, chapter("Notes", 6))
    result = Audit.call(sections)

    assert_equal [:stub_section], result.anomalies.map(&:code)
    assert result.good?
    assert_equal "section vide", result.reason_for(5)
  end

  test "un court livre en une seule section n'est pas signalé comme mal découpé" do
    assert_empty Audit.call([chapter("Nouvelle", 40_000)]).anomalies
  end
end
