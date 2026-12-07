require "test_helper"

# Découpage /4 : détection globale du pattern du livre, chapitres arabes nus, en-têtes récurrents,
# garde-fous contre les mots/nombres isolés en prose, et hiérarchie Parties / Chapitres.
class StructureParserTest < ActiveSupport::TestCase
  def parse(text)
    pages = [{ page: 1, cleaned_text: text, cleaned_start_char: 0, cleaned_end_char: text.length }]
    RomanPipeline::StructureParser.parse_document(text, pages)
  end

  def parse_pages(page_texts)
    text = +""
    pages = page_texts.each_with_index.map do |page_text, index|
      start_char = text.length
      text << page_text
      page = { page: index + 1, cleaned_text: page_text, cleaned_start_char: start_char,
               cleaned_end_char: text.length }
      text << "\n\n" unless index == page_texts.length - 1
      page
    end
    RomanPipeline::StructureParser.parse_document(text, pages)
  end

  def titles(text)
    parse(text).map { |s| s[:title] }
  end

  SAPIENS = <<~TEXT
    Copyright © Yuval Noah Harari, 2012

    I.\s

    \s

     La Révolution cognitive

    Empreinte de main humaine réalisée il y a environ 30 000 ans sur la paroi de la
    grotte Chauvet-Pont-d’Arc dans le sud de la France.

    1.\s

    \s

     Un animal insignifiant

    Il y a environ 13,5 milliards d’années, la matière apparaissait.
    Le dernier chapitre du livre en dira plus.

    [1]. Ann Gibbons, « Food for Thought », Science, 2007.

    2.

     L’Arbre de la connaissance

    Dans le chapitre précédent, nous avons vu que les Sapiens — on y reviendra au
    chapitre 16 – qui en expose les croyances et rituels principaux. Dans les
    faits, rien n’est simple.

    5.

     Hors séquence

    Ce numéro ne suit pas le précédent : ce n’est pas un titre.

    II.\s

    \s

     La Révolution agricole

    3.\s

    \s

     La plus grande escroquerie de

     l’histoire

    Pendant 2,5 millions d’années, les hommes se sont nourris de la cueillette.

    Épilogue

     Un animal devenu dieu ?

    Voici soixante-dix mille ans, Homo sapiens n’était encore qu’un animal.

    Remerciements

    Pour leurs conseils et leur aide : Sarai Aharoni, Dorit Aharonov, Amos
    Avisar, Tzafrir Barzilai.
  TEXT

  ARCANES = <<~TEXT
    MAXIME CHATTAM

    © Éditions Albin Michel, 2006

    PROLOGUE

     EXTRAIT DU BLOG

     DE KAMEL NASIR,

     12 SEPTEMBRE.

    Cette histoire est vraie.

    PREMIÈRE PARTIE

     LE MONDE DES OMBRES

    1

    C’était un jeudi. Yael se délassait dans un bain chaud.

    BLOG DE KAMEL NASIR.

    EXTRAIT 2.

    Le 11 septembre 2001 a ouvert un nouveau siècle.

    2

    Le vendredi était le jour du Shoggoth. Quand les Ben Laden payent
    200
    000 dollars pour une conférence.

    BLOG DE KAMEL NASIR.

    EXTRAIT 3.

    Savez-vous quelle est l’essence du pouvoir ?

    DEUXIÈME PARTIE

     LE ROYAUME DES THEORIES

    BLOG DE KAMEL NASIR.

    EXTRAIT 4.

    Bush, professeur à l’université A &
    M
    du Texas, rappelle l’importance de l’enquête, à bord du 4 x
    4
    et avec 5, 20 et
    100
    dollars.

    3

    Les freins de la 4L hurlèrent.

    TROISIÈME PARTIE

     L’EMPIRE
    DU CHAOS

    4

    Thomas s’était levé tôt.

    6

    Dimanche matin, un numéro manquant (5 absent) mais la suite reprend.

    7

    Yael se leva d’un bond.

    EPILOGUE

     BLOG DE KAMEL NASIR.

    J’ai connu un couple, il y a quelques années.
  TEXT

  test "Sapiens : parties et chapitres numérotés, épilogue et annexes ; renvois et numéros hors séquence ignorés" do
    assert_equal ["Début de l'œuvre", "I. La Révolution cognitive", "1. Un animal insignifiant",
                  "2. L’Arbre de la connaissance", "II. La Révolution agricole",
                  "3. La plus grande escroquerie de l’histoire", "Épilogue — Un animal devenu dieu ?",
                  "Remerciements"], titles(SAPIENS)
  end

  test "un numéro seul sans intitulé n'est pas un titre" do
    assert_equal ["Début de l'œuvre"], titles("Il compta :\n\n1.\n\ncomme ceci, puis il recommença\nla même opération.\n")
  end

  test "Petit Prince : les lignes du sommaire sont ignorées, « PREMIER CHAPITRE » est reconnu" do
    text = "Table des matières\nPREMIER CHAPITRE..........\nCHAPITRE II..........\n\n" \
           "PREMIER CHAPITRE\n\nLorsque j'avais six ans.\n\nCHAPITRE II\n\nJ'ai ainsi vécu seul.\n"
    assert_equal ["Table des matières", "PREMIER CHAPITRE", "CHAPITRE II"], titles(text)
  end

  test "les entrées de Contents ne deviennent pas des chapitres et le corps conserve ses pages" do
    sections = parse_pages([
      "Contents\nChapter 1: Three Years Earlier 3\nChapter 2: Present Time 8\n",
      "Chapter 1: Three Years Earlier\n#{'A' * 3_000}\n",
      "#{'B' * 2_000}\nChapter 2: Present Time\n",
      "#{'C' * 3_000}\n"
    ])

    assert_equal ["Début de l'œuvre", "Chapter 1: Three Years Earlier", "Chapter 2: Present Time"],
                 sections.map { |section| section[:title] }
    assert_equal [2, 3], [sections[1][:page_start], sections[1][:page_end]]
    assert_equal [3, 4], [sections[2][:page_start], sections[2][:page_end]]
    assert_operator sections[1][:text].length, :>, 4_000
    assert_operator sections[2][:text].length, :>, 2_000
  end

  test "romans déjà bien découpés : parties avec sous-titre et chapitres romains" do
    text = "PREMIERE PARTIE\n\nLES PSYCHOHISTORIENS\n\nI\n\nHari Seldon naquit.\n\nII\n\nGaal Dornick arriva.\n" \
           "\nChapitre 3 : Le départ\n\nIls partirent.\n"
    sections = parse(text)
    assert_equal ["PREMIERE PARTIE — LES PSYCHOHISTORIENS", "I", "II", "Chapitre 3 : Le départ"],
                 sections.map { |s| s[:title] }
    assert_equal :part, sections[0][:kind]
    assert_equal false, sections[0][:has_body]
    assert_equal [0, 0, 0], sections[1..3].map { |s| s[:parent_index] }
  end

  test "Les Arcanes du Chaos : chapitres arabes nus, extraits récurrents, parties multi-lignes, faux positifs écartés" do
    sections = parse(ARCANES)
    assert_equal [
      "Début de l'œuvre",
      "PROLOGUE — EXTRAIT DU BLOG DE KAMEL NASIR, 12 SEPTEMBRE.",
      "PREMIÈRE PARTIE — LE MONDE DES OMBRES",
      "1",
      "BLOG DE KAMEL NASIR. — EXTRAIT 2.",
      "2",
      "BLOG DE KAMEL NASIR. — EXTRAIT 3.",
      "DEUXIÈME PARTIE — LE ROYAUME DES THEORIES",
      "BLOG DE KAMEL NASIR. — EXTRAIT 4.",
      "3",
      "TROISIÈME PARTIE — L’EMPIRE DU CHAOS",
      "4",
      "6",
      "7",
      "EPILOGUE — BLOG DE KAMEL NASIR."
    ], sections.map { |s| s[:title] }

    # Hiérarchie et marquage des parties sans corps narratif propre
    assert_equal %i[part part part], sections.values_at(2, 7, 10).map { |s| s[:kind] }
    assert_equal [false, false, false], sections.values_at(2, 7, 10).map { |s| s[:has_body] }
    assert_equal 2, sections[3][:parent_index]
    assert_equal 7, sections[8][:parent_index]
    assert_equal 10, sections[11][:parent_index]
    assert_nil sections[14][:parent_index], "l'épilogue ferme la dernière partie"
  end

  test "reprise à I ou 1 après chaque PARTIE et rejet de M isolé en début de séquence" do
    text = "PREMIERE PARTIE\n\nI\n\nDébut.\n\nII\n\nSuite.\n\nDEUXIEME PARTIE\n\nI\n\nReprise à 1.\n\nII\n\nFin.\n"
    assert_equal ["PREMIERE PARTIE", "I", "II", "DEUXIEME PARTIE", "I", "II"], titles(text)
  end

  test "la version du découpage change (les corpus découpés avant restent identifiables)" do
    assert_equal "section-boundaries/5", RomanPipeline::StructureParser::VERSION
  end
end
