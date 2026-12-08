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

  def pages_for(page_texts)
    text = +""
    pages = page_texts.each_with_index.map do |page_text, index|
      start_char = text.length
      text << page_text
      page = { page: index + 1, cleaned_text: page_text, cleaned_start_char: start_char, cleaned_end_char: text.length }
      text << "\n\n" unless index == page_texts.length - 1
      page
    end
    [text, pages]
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

  PROSE = "Il marchait lentement vers la porte du silo, sans se retourner une seule fois.\n" * 4
  Entry = RomanPipeline::PdfOutline::Entry

  def segment_pages(page_texts, outline: nil)
    text = +""
    pages = page_texts.each_with_index.map do |page_text, index|
      start_char = text.length
      text << page_text
      page = { page: index + 1, cleaned_text: page_text, cleaned_start_char: start_char, cleaned_end_char: text.length }
      text << "\n\n" unless index == page_texts.length - 1
      page
    end
    RomanPipeline::StructureParser.segment(text, pages, outline: outline)
  end

  def entry(title, page, depth: 0, children: 0) = Entry.new(title: title, page: page, depth: depth, children: children)

  test "Wool : sommaire « Chapter N » et corps en numéros nus, la dernière entrée suivie des pages liminaires" do
    sections = parse_pages([
      "Contents\n\nChapter 1\nChapter 2: Present Time\nChapter 3\n",
      "About the Book\n\n#{PROSE}",
      "1\n\n#{PROSE}", "2\n\n#{PROSE}", "3\n\n#{PROSE}"
    ])

    assert_equal %w[Contents 1 2 3], sections.map { |s| s[:title] }
    assert_match "About the Book", sections[0][:text], "les pages liminaires restent avec le sommaire"
  end

  test "sommaire en fin de livre, avec numéros de page et sans intitulé : une seule section « Table des matières »" do
    sections = parse_pages([
      "Chapter 1: The Start\n\n#{PROSE}", "Chapter 2: The Road\n\n#{PROSE}", "Chapter 3: The End\n\n#{PROSE}",
      "Chapter 1: The Start 3\nChapter 2: The Road 9\nChapter 3: The End 14\n"
    ])

    assert_equal ["Chapter 1: The Start", "Chapter 2: The Road", "Chapter 3: The End", "Table des matières"],
                 sections.map { |s| s[:title] }
    assert_nil sections.last[:parent_index]
  end

  test "Two Towers : « BOOK THREE » et le premier chapitre en haut de page appartiennent au corps, pas au sommaire" do
    sections = parse_pages([
      "1\n2\n3\n", "BOOK THREE\n",
      "Chapter 1\n\nTHE DEPARTURE OF BOROMIR\n\n#{PROSE}", "Chapter 2\n\nTHE RIDERS OF ROHAN\n\n#{PROSE}"
    ])

    assert_equal ["Début de l'œuvre", "BOOK THREE", "Chapter 1 — THE DEPARTURE OF BOROMIR", "Chapter 2 — THE RIDERS OF ROHAN"],
                 sections.map { |s| s[:title] }
    assert_equal :part, sections[1][:kind]
    assert_equal [1, 1], sections[2..3].map { |s| s[:parent_index] }
  end

  test "le sommaire guide le découpage : un intitulé du corps non reconnu est retrouvé en haut de page" do
    parser = RomanPipeline::StructureParser.new(*pages_for([
      "Contents\nChapter 1: The Silo\nChapter 2: The Mayor\nChapter 3: The Mechanic\n",
      "The Silo\n\n#{PROSE}", "The Mayor\n\n#{PROSE}", "The Mechanic\n\n#{PROSE}"
    ]))

    assert_equal ["Contents", "The Silo", "The Mayor", "The Mechanic"], parser.sections.map { |s| s[:title] }
    assert_equal [3, 3], parser.table_of_contents_concordance
  end

  test "un appel de note isolé au milieu d'une page n'est pas pris pour un chapitre annoncé par le sommaire" do
    sections = parse_pages([
      "Sommaire\nChapitre 1\nChapitre 2\nChapitre 3\n",
      "#{PROSE}\n1\n\n#{PROSE}", "#{PROSE}\n2\n#{PROSE}"
    ])

    assert_equal ["Sommaire"], sections.map { |s| s[:title] }
  end

  test "Prime Time : titre collé au texte en haut de page" do
    sections = parse_pages([
      "PRIME TIME\n", "Prologue Aujourd’hui, la mer était d’un gris opaque, veinée d’ourlets d’écume.\n#{PROSE}",
      "#{PROSE}", "Épilogue Toujours la même, jamais la même, la mer venait et repartait.\n#{PROSE}"
    ])

    assert_equal ["Début de l'œuvre", "Prologue", "Épilogue"], sections.map { |s| s[:title] }
    assert sections[1][:text].start_with?("Prologue Aujourd’hui"), "le texte du prologue est conservé"
  end

  test "Nexus : les intertitres des notes de fin reprenant les chapitres restent dans « Notes »" do
    sections = parse_pages([
      "PROLOGUE\n\n#{PROSE}", "CHAPTER 1\n\n#{PROSE}", "CHAPTER 2\n\n#{PROSE}",
      "Notes\n\nPROLOGUE\n\n1. Harari, Sapiens, 2014.\n",
      "CHAPTER 1: WHAT IS INFORMATION?\n\n1. Shannon, A Mathematical Theory, 1948.\n",
      "CHAPTER 2: STORIES\n\n1. Dunbar, Grooming, 1996.\n"
    ])

    assert_equal ["PROLOGUE", "CHAPTER 1", "CHAPTER 2", "Notes"], sections.map { |s| s[:title] }
  end

  test "une section réduite à son titre rejoint la suivante ; un chapitre court mais rédigé est conservé" do
    sections = parse_pages([
      "I\n\n#{PROSE}", "II\n\nRéveil…\n\nC’était bien un petit chat, après tout.\n", "III\n\n#{PROSE}",
      "Cartes\n", "Remerciements\n\n#{PROSE}"
    ])

    assert_equal %w[I II III Remerciements], sections.map { |s| s[:title] }
    assert sections.last[:text].start_with?("Cartes"), "la section vide est fusionnée avec la suivante"
  end

  test "parties anglaises et variantes : « Part 1 – Holston », « BOOK FOUR » ; « Part of » en prose n'en est pas une" do
    text = "Part 1 – Holston\n\n1\n\nPart of the problem was the silo itself.\n\n2\n\nHe climbed again.\n" \
           "\nBOOK FOUR\n\n1\n\nAnother morning.\n\n2\n\nThe end of the climb.\n"
    sections = parse(text)

    assert_equal ["Part 1 – Holston", "1", "2", "BOOK FOUR", "1", "2"], sections.map { |s| s[:title] }
    assert_equal %i[part chapter chapter part chapter chapter], sections.map { |s| s[:kind] }
  end

  test "signets du PDF : pièces liminaires écartées, parties imbriquées, épilogue hors partie, titre situé dans sa page" do
    outline = [entry("Cover", 1), entry("Contents", 1), entry("Part 1 – Holston", 2, children: 2),
               entry("Chapter 1", 2, depth: 1), entry("Chapter 2", 3, depth: 1), entry("Chapter 3", 4), entry("Epilogue", 5)]
    result = segment_pages(["Contents\nPart 1\n", "Part 1 – Holston\n\nChapter 1\n\n#{PROSE}", "Chapter 2\n\n#{PROSE}",
                            "Chapter 3\n\n#{PROSE}", "Epilogue\n\n#{PROSE}"], outline: outline)
    sections = result[:sections]

    assert_equal "outline", result[:source]
    assert_equal ["Début de l'œuvre", "Part 1 – Holston", "Chapter 1", "Chapter 2", "Chapter 3", "Epilogue"],
                 sections.map { |s| s[:title] }
    assert_equal [nil, nil, 1, 1, nil, nil], sections.map { |s| s[:parent_index] }
    assert sections[2][:text].start_with?("Chapter 1"), "le chapitre commence à son titre, pas en haut de page"
  end

  test "signets à plat : « BOOK I » au même niveau que ses chapitres les regroupe" do
    outline = [entry("Prologue", 1), entry("BOOK I", 2), entry("Chapter 1", 3), entry("Chapter 2", 4)]
    sections = segment_pages(["Prologue\n\n#{PROSE}", "BOOK I\n", "Chapter 1\n\n#{PROSE}", "Chapter 2\n\n#{PROSE}"],
                             outline: outline)[:sections]

    assert_equal [%w[Prologue chapter], ["BOOK I", "part"], ["Chapter 1", "chapter"], ["Chapter 2", "chapter"]],
                 sections.map { |s| [s[:title], s[:kind].to_s] }
    assert_equal [nil, nil, 1, 1], sections.map { |s| s[:parent_index] }
  end

  test "arbitrage : signets trop grossiers ou inutilisables, le découpage du texte est conservé" do
    pages = (1..9).map { |n| "Chapitre #{n}\n\n#{PROSE}" }

    assert_equal "text", segment_pages(pages, outline: [entry("Le livre", 1)])[:source]
    coarse = [entry("Début", 1), entry("Milieu", 4), entry("Fin", 7)]
    assert_equal "text", segment_pages(pages, outline: coarse)[:source]
    assert_equal "text", segment_pages(pages)[:source]
  end

  test "Les Deux Tours (VF) : « CHAPITRE TROIS » en toutes lettres, intitulé sur la ligne suivante, sous LIVRE III / IV" do
    sections = parse_pages([
      "LIVRE III\n\nCHAPITRE PREMIER\n\nLE DÉPART DE BOROMIR\n\n#{PROSE}",
      "CHAPITRE DEUX\n\nLES CAVALIERS DE ROHAN\n\n#{PROSE}",
      "CHAPITRE TROIS\n\nL’OUROUK-HAI\n\n#{PROSE}",
      "CHAPITRE QUATRE\n\nSYLVEBARBE\n\n#{PROSE}",
      "LIVRE IV\n\nCHAPITRE PREMIER\n\nL’APPRIVOISEMENT DE SMÉAGOL\n\n#{PROSE}",
      "CHAPITRE DEUX\n\nLA TRAVERSÉE DES MARAIS\n\n#{PROSE}",
      "CHAPITRE ONZE\n\nLE PALANTIR\n\n#{PROSE}"
    ])

    assert_equal ["LIVRE III", "CHAPITRE PREMIER — LE DÉPART DE BOROMIR", "CHAPITRE DEUX — LES CAVALIERS DE ROHAN",
                  "CHAPITRE TROIS — L’OUROUK-HAI", "CHAPITRE QUATRE — SYLVEBARBE", "LIVRE IV",
                  "CHAPITRE PREMIER — L’APPRIVOISEMENT DE SMÉAGOL", "CHAPITRE DEUX — LA TRAVERSÉE DES MARAIS",
                  "CHAPITRE ONZE — LE PALANTIR"],
                 sections.map { |s| s[:title] }
    assert_equal [0, 0, 0, 0], sections[1..4].map { |s| s[:parent_index] }
    assert_equal [5, 5, 5], sections[6..8].map { |s| s[:parent_index] }
  end

  test "un numéro romain n'est jamais vide : « CHAPITRE DERNIER » n'est pas lu « CHAPITRE » + « DERNIER »" do
    pattern = RomanPipeline::StructureParser::CHAPTER_WORD
    assert_equal %w[DEUX XIV 12 One], ["CHAPITRE DEUX", "Chapter XIV: The Return", "CHAPTER 12", "Chapter One"]
      .map { |line| line.match(pattern)[:number] }
    assert_nil "CHAPITRE DERNIER".match(pattern)
    assert_nil "CHAPITRE IIII".match(pattern)
  end

  test "Le Tour du monde : page de titre + sommaire et notice de l'éditeur hors œuvre, chapitres intacts" do
    outline = [entry("Table des matières", 1), entry("I DANS LEQUEL PHILEAS FOGG ET PASSEPARTOUT S’ACCEPTENT RÉCIP", 2),
               entry("II OÙ PASSEPARTOUT EST CONVAINCU", 3), entry("III OÙ S’ENGAGE UNE CONVERSATION", 4),
               entry("À propos de cette édition électronique", 5)]
    text, pages = pages_for([
      "Jules Verne\n\nLE TOUR DU MONDE EN\nQUATRE-VINGTS JOURS\n\n(1873)\n\nTable des matières\n\n" \
      "I DANS LEQUEL PHILEAS FOGG ET PASSEPARTOUT\nS’ACCEPTENT RÉCIPROQUEMENT.................6\n\n" \
      "II OÙ PASSEPARTOUT EST CONVAINCU.................12\n\nIII OÙ S’ENGAGE UNE CONVERSATION.................17\n",
      "I\n\nDANS LEQUEL PHILEAS FOGG ET PASSEPARTOUT S’ACCEPTENT\n\n#{PROSE}",
      "II\n\nOÙ PASSEPARTOUT EST CONVAINCU\n\n#{PROSE}", "III\n\nOÙ S’ENGAGE UNE CONVERSATION\n\n#{PROSE}",
      "À propos de cette édition électronique\n\nTexte libre de droits.\n\nCorrections, édition, conversion " \
      "informatique et publication par le groupe :\n\nEbooks libres et gratuits\n\nhttp://www.ebooksgratuits.com/\n"
    ])
    result = RomanPipeline::StructureParser.segment(text, pages, outline: outline)
    sections = result[:sections]

    assert_equal "outline", result[:source]
    assert_equal ["Début de l'œuvre", "I DANS LEQUEL PHILEAS FOGG ET PASSEPARTOUT S’ACCEPTENT RÉCIP",
                  "II OÙ PASSEPARTOUT EST CONVAINCU", "III OÙ S’ENGAGE UNE CONVERSATION",
                  "À propos de cette édition électronique"], sections.map { |s| s[:title] }
    assert_equal [true, false, false, false, true], sections.map { |s| s[:paratext] }
    chunked = RomanPipeline::Chunker.new.build(sections).map { |c| c[:chapter_title] }.uniq
    assert_equal sections[1..3].map { |s| s[:title] }, chunked, "ni le sommaire ni la notice ne sont indexés"
  end

  test "préambule ou sommaire SANS phrase rédigée : paratexte ; avec une dédicace, même justifiée et coupée : œuvre" do
    toc = "Table des matières\nPREMIER CHAPITRE..........\nCHAPITRE II..........\n\n"
    body = "PREMIER CHAPITRE\n\nLorsque j'avais six ans.\n\nCHAPITRE II\n\nJ'ai ainsi vécu seul.\n"
    dedication = "À LÉON WERTH\n\nJe demande pardon aux enfants d’avoir dédié ce livre à une\n" \
                 "grande personne. J’ai une excuse sérieuse : cette grande per-\nsonne est le meilleur ami\n\n"
    poem = "Trois Anneaux pour les rois Elfes sous le ciel,\nAu Pays de Mordor où s’étendent les Ombres.\n\n"

    assert_equal [true, false, false], parse(toc + body).map { |s| s[:paratext] }
    assert_equal [false, false, false], parse(toc + dedication + body).map { |s| s[:paratext] }
    assert_equal [true, false, false], parse("LE PETIT PRINCE\n\n(1943)\n\n#{body}").map { |s| s[:paratext] }
    assert_equal [false, false, false], parse("LE SEIGNEUR DES ANNEAUX\n\n#{poem}#{body}").map { |s| s[:paratext] }
  end

  test "Alice : les notes placées après la notice de l'éditeur restent indexées dans une section « Notes »" do
    outline = [entry("CHAPITRE I", 1), entry("CHAPITRE II", 2), entry("CHAPITRE III", 3),
               entry("À propos de cette édition électronique", 4)]
    sections = segment_pages([
      "CHAPITRE I\n\n#{PROSE}", "CHAPITRE II\n\n#{PROSE}", "CHAPITRE III\n\n#{PROSE}",
      "À propos de cette édition électronique\n\nTexte libre de droits.\n\nEbooks libres et gratuits\n\n{1}\n\n" \
      "En anglais : Antipathies. Jeu de mots intraduisible.\n\n{2}\n\nParodie d’un poème de Jane Taylor.\n"
    ], outline: outline)[:sections]

    assert_equal ["CHAPITRE I", "CHAPITRE II", "CHAPITRE III", "À propos de cette édition électronique", "Notes"],
                 sections.map { |s| s[:title] }
    assert_equal [false, false, false, true, false], sections.map { |s| s[:paratext] }
    assert sections.last[:text].start_with?("{1}")
    assert_no_match(/Ebooks/, sections.last[:text])
  end

  test "notices de l'éditeur en fin de livre (guide de lecture, Copyright) : paratexte ; entretien : œuvre" do
    outline = [entry("Chapter 1", 1), entry("Chapter 2", 2), entry("Chapter 3", 3),
               entry("Q&A With Author Hugh Howey", 4), entry("Reading Group Questions on Wool", 5),
               entry("Copyright", 6)]
    sections = segment_pages([
      "Chapter 1\n\n#{PROSE}", "Chapter 2\n\n#{PROSE}", "Chapter 3\n\n#{PROSE}",
      "Q&A With Author Hugh Howey\n\nQ: Is this really the end?\n\nA: Every end is a new beginning.\n",
      "Reading Group Questions on Wool\n\nWhy does Holston want to go cleaning?\n",
      "Copyright\n\n© 2013 by Hugh Howey. All rights reserved.\n"
    ], outline: outline)[:sections]

    assert_equal [false, false, false, false, true, true], sections.map { |s| s[:paratext] }
  end

  test "garde-fou : une notice d'éditeur trop longue a sans doute avalé du texte, elle reste dans l'œuvre" do
    outline = [entry("Chapter 1", 1), entry("Chapter 2", 2), entry("Chapter 3", 3), entry("Copyright", 4)]
    long = PROSE * (2 * RomanPipeline::StructureParser::PARATEXT_MAX_CHARS / PROSE.length)
    sections = segment_pages(["Chapter 1\n\n#{PROSE}", "Chapter 2\n\n#{PROSE}", "Chapter 3\n\n#{PROSE}",
                              "Copyright\n\n#{long}"], outline: outline)[:sections]

    assert_equal "Copyright", sections.last[:title]
    assert_equal false, sections.last[:paratext]
  end

  test "titres du paratexte d'édition, en toutes casses ; jamais une pièce de l'auteur ni un chapitre" do
    paratext = ["À propos de cette édition électronique", "À PROPOS DE CETTE ÉDITION ÉLECTRONIQUE",
                "a propos de cette edition", "Copyright", "COPYRIGHT", "Mentions légales", "Du même auteur",
                "DU MÊME AUTEUR", "Also by Hugh Howey", "Reading Group Questions on Wool", "Table des matières",
                "TABLE DES MATIÈRES", "Contents", "Sommaire"]
    work = ["Notes", "Remerciements", "Préface", "Épilogue", "Dédicace", "Q&A With Author Hugh Howey",
            "À propos de Phileas Fogg", "XII Copyright et contrefaçon", "Chapitre 3"]

    assert paratext.all? { |title| RomanPipeline::StructureParser.edition_matter_title?(title) }
    assert work.none? { |title| RomanPipeline::StructureParser.edition_matter_title?(title) }
  end

  test "la version du découpage change (les corpus découpés avant restent identifiables)" do
    assert_equal "section-boundaries/8", RomanPipeline::StructureParser::VERSION
  end
end
