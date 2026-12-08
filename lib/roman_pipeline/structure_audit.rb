module RomanPipeline
  # Évalue la QUALITÉ du découpage structurel d'un livre (sections produites par StructureParser),
  # sans appel IA et sans relire le PDF : utilisable avant traitement (analyse gratuite) comme après
  # (version de corpus en base, via Roman::CorpusReport#structure_audit).
  #
  # Entrée : sections [{ title:, kind: "chapter"|"part", chars:, parent_index:, preamble:, paratext: }] dans l'ordre
  # du livre.
  # Sortie : score 0–100 explicable, niveau (:good / :warning / :poor), anomalies, sections suspectes.
  #
  # Anomalies détectées (constatées sur Wool, Prime Time, The Two Towers, Nexus, The Power of Play…) :
  #  - toc_as_chapters   : suite d'au moins 3 sections quasi vides consécutives = sommaire découpé en chapitres ;
  #  - dominant_section  : une section concentre l'essentiel du texte = titres du corps non reconnus ;
  #  - numbering_restart : la numérotation repart en arrière sans changement de partie = chapitres en double
  #                        (sommaire + corps) ou parties non reconnues ;
  #  - part_as_chapter   : titre de partie (« DEUXIEME PARTIE », « BOOK FOUR ») typé comme un chapitre ;
  #  - stub_section      : section isolée quasi vide (titre seul, « Notes » vide…).
  # Les parties (kind "part"), le préambule « Début de l'œuvre » et le paratexte d'édition (table des matières,
  # notice de l'éditeur : StructureParser#paratext?) sont exclus des contrôles de taille.
  class StructureAudit
    VERSION = "structure-audit/1"

    STUB_CHARS = 250          # en dessous : titre seul, sans matière narrative
    TOC_RUN_MIN = 3           # sections quasi vides consécutives à partir desquelles on parle de sommaire
    DOMINANT_SHARE = 0.45     # part du texte au-delà de laquelle une section « avale » le livre
    DOMINANT_MIN_CHARS = 60_000
    GOOD_SCORE = 80
    WARNING_SCORE = 55

    Anomaly = Struct.new(:code, :severity, :message, :sections, :penalty, keyword_init: true)
    Result = Struct.new(:score, :level, :anomalies, :flagged, :stub_count, :leaf_count, keyword_init: true) do
      def good? = level == :good
      def poor? = level == :poor
      # Sections suspectes : index de section -> libellé court de l'anomalie.
      def reason_for(index) = flagged[index]
    end

    PREAMBLE_TITLE = "Début de l'œuvre".freeze # Chapter::PREAMBLE_TITLE, sans dépendre de Rails

    LEVEL_LABELS = { good: "Structure fiable", warning: "Structure à vérifier", poor: "Structure défaillante" }.freeze

    # Titre de partie (« DEUXIEME PARTIE », « Part 1 – Holston », « BOOK FOUR », « LIVRE II »).
    PART_TITLE = /\A(?:(?:\p{L}+\s+)?(?i:partie|part|book|livre|tome)\b|(?i:partie|part|book|livre|tome)\s+\S+)/
    NUMBER = /\A(?:(?i:chapitre|chapter|chap\.?)\s+)?(?<n>\d{1,3}|[MDCLXVI]{1,7})\b/

    def self.call(sections) = new(sections).call

    # Sections telles que StructureParser les produit (avant enregistrement en base).
    def self.for_parser_sections(sections)
      call(sections.map do |s|
        { title: s[:title], kind: s[:kind].to_s, chars: s[:canonical_end_char] - s[:canonical_start_char],
          parent_index: s[:parent_index], preamble: s[:title] == PREAMBLE_TITLE, paratext: s[:paratext] == true }
      end)
    end

    def initialize(sections)
      @sections = sections.each_with_index.map { |s, i| s.to_h.merge(index: i) }
    end

    def call
      anomalies = [toc_as_chapters, dominant_section, part_as_chapter, numbering_restart, isolated_stubs].compact
      flagged = {}
      anomalies.each { |a| a.sections.each { |i| flagged[i] ||= short_reason(a.code) } }
      score = [100 - anomalies.sum(&:penalty), 0].max.round
      Result.new(score: score, level: level_for(score), anomalies: anomalies.sort_by { |a| -a.penalty },
                 flagged: flagged, stub_count: stubs.size, leaf_count: leaves.size)
    end

    private

    def leaves = (@leaves ||= @sections.reject { |s| s[:kind].to_s == "part" || s[:preamble] || s[:paratext] })
    def stubs = (@stubs ||= leaves.select { |s| s[:chars].to_i < STUB_CHARS })
    def part_like?(section) = section[:kind].to_s != "part" && section[:title].to_s.strip.match?(PART_TITLE)
    def total_chars = (@total_chars ||= leaves.sum { |s| s[:chars].to_i })

    # Suites de sections quasi vides consécutives (les parties intercalées ne rompent pas la suite).
    def stub_runs
      @stub_runs ||= begin
        runs = [[]]
        @sections.each do |s|
          next if s[:kind].to_s == "part"

          if s[:chars].to_i < STUB_CHARS && !s[:preamble] && !s[:paratext]
            runs.last << s[:index]
          elsif runs.last.any?
            runs << []
          end
        end
        runs.select { |r| r.size >= TOC_RUN_MIN }
      end
    end

    def toc_as_chapters
      return if stub_runs.empty?

      indices = stub_runs.flatten
      share = indices.size.to_f / [leaves.size, 1].max
      Anomaly.new(
        code: :toc_as_chapters, severity: :high, sections: indices, penalty: [25 + (35 * share), 60].min,
        message: "#{indices.size} sections consécutives sans contenu (titres seuls) : le sommaire du livre a " \
                 "probablement été découpé comme des chapitres. " \
                 "Chacune coûte un résumé inutile et fausse la navigation."
      )
    end

    def dominant_section
      # Le préambule compte ici : quand aucun titre n'est reconnu, c'est lui qui avale le livre.
      candidates = @sections.reject { |s| s[:kind].to_s == "part" }
      total = candidates.sum { |s| s[:chars].to_i }
      return if total < DOMINANT_MIN_CHARS

      biggest = candidates.max_by { |s| s[:chars].to_i }
      share = biggest[:chars].to_f / total
      return if share < DOMINANT_SHARE

      Anomaly.new(
        code: :dominant_section, severity: :high, sections: [biggest[:index]], penalty: 50 * share,
        message: "La section « #{biggest[:title]} » contient #{(share * 100).round} % du texte : les titres de " \
                 "chapitre du corps du livre n'ont pas été reconnus."
      )
    end

    # Partie reconnue comme simple chapitre : la hiérarchie Parties / Chapitres est perdue.
    def part_as_chapter
      indices = leaves.select { |s| part_like?(s) }.map { |s| s[:index] }
      return if indices.empty?

      Anomaly.new(
        code: :part_as_chapter, severity: :medium, sections: indices, penalty: [10 + indices.size, 15].min,
        message: "#{indices.size} titre(s) de partie traité(s) comme des chapitres : la hiérarchie " \
                 "Parties / Chapitres du livre est perdue."
      )
    end

    # Numérotation qui repart en arrière (ex. 82 puis 1) sans changement de partie : chaque notation
    # (arabe, romaine) forme sa propre suite, et un titre de partie, même mal typé, remet les compteurs à zéro.
    def numbering_restart
      previous = {}
      restarts = []
      leaves.each do |s|
        if part_like?(s)
          previous.clear
          next
        end
        number, notation = chapter_number(s[:title])
        next unless number

        last = previous[notation]
        restarts << s[:index] if last && number <= last[:number] && last[:parent_index] == s[:parent_index]
        previous[notation] = { number: number, parent_index: s[:parent_index] }
      end
      return if restarts.empty?

      Anomaly.new(
        code: :numbering_restart, severity: :medium, sections: restarts, penalty: 15,
        message: "La numérotation des chapitres repart en arrière #{restarts.size} fois sans nouvelle partie : " \
                 "chapitres en double (sommaire puis corps) ou parties non reconnues (« Part 1 », « BOOK FOUR »…)."
      )
    end

    def isolated_stubs
      in_runs = stub_runs.flatten
      isolated = stubs.reject { |s| part_like?(s) }.map { |s| s[:index] } - in_runs
      return if isolated.empty?

      Anomaly.new(
        code: :stub_section, severity: :low, sections: isolated, penalty: [3 * isolated.size, 15].min,
        message: "#{isolated.size} section(s) isolée(s) quasi vide(s) (titre seul ou séparateur pris pour un chapitre)."
      )
    end

    def chapter_number(title)
      match = title.to_s.strip.match(NUMBER)
      return unless match

      raw = match[:n]
      return [raw.to_i, :arabic] if raw.match?(/\A\d+\z/)
      return unless raw.match?(/\A#{StructureParser::ROMAN.source}\z/o)

      values = { "I" => 1, "V" => 5, "X" => 10, "L" => 50, "C" => 100, "D" => 500, "M" => 1000 }
      digits = raw.chars.map { |c| values.fetch(c) }
      [digits.each_with_index.sum { |value, i| digits[i + 1].to_i > value ? -value : value }, :roman]
    end

    def short_reason(code)
      { toc_as_chapters: "entrée du sommaire", dominant_section: "section anormalement longue",
        numbering_restart: "numérotation en double", part_as_chapter: "partie non reconnue",
        stub_section: "section vide" }.fetch(code)
    end

    def level_for(score)
      return :good if score >= GOOD_SCORE
      return :warning if score >= WARNING_SCORE

      :poor
    end
  end
end
