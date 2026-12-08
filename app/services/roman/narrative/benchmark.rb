# WI-1b : confronte le registre des événements d'un backbone à un jeu de référence relu à la main
# (config/narrative_benchmarks/<titre du livre>.yml ; docs/NARRATIVE_BACKBONE_PHASE0.md § 5.1 et § 1.3).
# Les événements sont retrouvés par chapitre et par motifs (titre et description : une citation déborde souvent sur
# les faits voisins), jamais par identifiant local : le même jeu vaut d'une base et d'une version à l'autre.
# Lecture seule, aucun appel IA.
# C'est une aide à la relecture humaine, pas un juge : chaque résultat montre l'événement retenu et sa citation.
#   Roman::Narrative::Benchmark.call(backbone) # => Report (events, checks)
module Roman
  module Narrative
    class Benchmark
      DIR = Rails.root.join("config/narrative_benchmarks")

      # status : :verified (son titre le dit, confirmé par une citation), :unproven (son titre le dit, sans citation),
      #          :mentioned (seule la description d'un événement le dit : à relire), :missing
      EventResult = Struct.new(:id, :label, :status, :event, keyword_init: true)
      CheckResult = Struct.new(:id, :label, :ok, :detail, :events, keyword_init: true)
      Report = Struct.new(:backbone, :path, :events, :checks, keyword_init: true) do
        def found = events.count { |r| r.status != :missing }
        def count(status) = events.count { |r| r.status == status }
        def failed_checks = checks.reject(&:ok)
      end

      def self.path_for(book) = DIR.join("#{book.title.parameterize}.yml")

      def self.call(backbone, path: path_for(backbone.book))
        raise ArgumentError, "aucun jeu de référence pour « #{backbone.book.title} » (#{path})" unless File.exist?(path)

        new(backbone, YAML.safe_load_file(path)).call.tap { |report| report.path = path }
      end

      def initialize(backbone, reference)
        @backbone = backbone
        @reference = reference
        @events = backbone.narrative_events.includes(:chapter, narrative_evidences: [], narrative_participants: :entity)
                          .narrative_ordered.to_a
      end

      def call
        results = Array(@reference["events"]).map { |ref| find(ref) }
        @by_id = results.index_by(&:id)
        Report.new(backbone: @backbone, events: results, checks: Array(@reference["checks"]).map { |c| check(c) })
      end

      private

      def find(ref)
        event = matching(ref).min_by { |e| [titled?(e, ref) ? 0 : 1, canon?(e) ? 0 : 1, e.narrative_order] }
        status = if event.nil? then :missing
                 elsif !titled?(event, ref) then :mentioned
                 elsif canon?(event) then :verified
                 else :unproven
                 end
        EventResult.new(id: ref["id"], label: ref["label"], status: status, event: event)
      end

      # Événements non rejetés des chapitres indiqués dont le texte porte tous les motifs « all » et aucun « none ».
      def matching(ref)
        chapters = Array(ref["chapters"])
        @events.select do |event|
          next false if event.validation_status == "rejected" || chapters.exclude?(event.chapter.position)

          text = normalize("#{event.title} #{event.description}")
          Array(ref["all"]).all? { |pattern| text.match?(regex(pattern)) } &&
            Array(ref["none"]).none? { |pattern| text.match?(regex(pattern)) }
        end
      end

      def titled?(event, ref)
        title = normalize(event.title)
        Array(ref["all"]).all? { |pattern| title.match?(regex(pattern)) }
      end

      def check(spec)
        result = CheckResult.new(id: spec["id"], label: spec["label"], events: [])
        if spec["forbid"]
          wrong = matching(spec["forbid"]).select { |e| canon?(e) }
          result.ok = wrong.empty?
          result.events = wrong
          result.detail = wrong.empty? ? "aucun événement confirmé ne l'affirme" : "affirmé par le registre"
        elsif spec["agent"]
          agent_check(result, spec["agent"])
        elsif (pair = spec["story_before"] || spec["narrative_before"])
          order_check(result, pair, spec["story_before"] ? :story_order : :narrative_order)
        end
        result
      end

      def agent_check(result, spec)
        event = @by_id.fetch(spec["event"]).event
        return missing(result, spec["event"]) unless event

        agents = event.narrative_participants.select { |p| p.role == "agent" }.map { |p| p.entity.name }
        result.ok = agents.any? { |name| normalize(name).match?(regex(spec["name"])) }
        result.events = [event]
        result.detail = "agents : #{agents.presence&.join(', ') || 'aucun'}"
      end

      def order_check(result, pair, attribute)
        first, second = pair.map { |id| @by_id.fetch(id).event }
        return missing(result, pair.find { |id| @by_id.fetch(id).event.nil? }) unless first && second

        result.ok = first.public_send(attribute) < second.public_send(attribute)
        result.events = [first, second]
        label = attribute == :story_order ? "rangs dans l'histoire" : "rangs dans le récit"
        result.detail = "#{label} : #{pair[0]} = #{first.public_send(attribute)}, " \
                        "#{pair[1]} = #{second.public_send(attribute)}"
      end

      def missing(result, id)
        result.ok = false
        result.detail = "#{id} n'a pas été retrouvé"
        result
      end

      def canon?(event) = %w[verified human_validated].include?(event.validation_status)

      def normalize(text) = TextNormalizer.normalize(text)

      # Alternatives cherchées en début de mot, sur un texte normalisé (minuscules, sans accents ni ponctuation).
      def regex(pattern)
        (@regexes ||= {})[pattern] ||= Regexp.new("(?<![a-z0-9])(?:#{pattern.split('|').map(&:strip).join('|')})")
      end
    end
  end
end
