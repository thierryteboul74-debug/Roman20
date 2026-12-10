# Suivi en direct de la construction d'un Narrative Backbone (page interne /books/:id/backbone, administrateurs).
# Étapes déduites des appels IA du run narrative_build (llm_calls), sans rien écrire : fiches personnages, puis
# événements (synopsis par lots, puis chapitre par chapitre), vérification sur le texte, embranchements.
# Totaux estimés comme les passes les calculent (lots du synopsis, chapitres, lots de passages) ; temps restant
# mesuré sur le rythme réel des appels de l'étape (à défaut, une durée type). Lecture seule, aucun appel IA.
module Roman
  module Narrative
    class BuildProgress
      Phase = Struct.new(:key, :label, :purpose, :done, :total, :state, keyword_init: true) do
        def percent = total.to_i.positive? ? (100.0 * done / total).round.clamp(0, 100) : nil
        def remaining = [total.to_i - done.to_i, 0].max
      end

      STALL = 3.minutes # sans aucun appel depuis ce délai : traitement arrêté (serveur redémarré)
      DEFAULT_WALL = { "character_profile" => 1.5, "narrative_extraction" => 6.0,
                       "narrative_verification" => 5.0, "branches" => 12.0 }.freeze
      BRANCH_PROMPT = "Grands moments"

      attr_reader :backbone

      def initialize(backbone)
        @backbone = backbone
        @run = backbone.pipeline_run
        @layers = Builder.layers(Array(@run.ai_config.dig("narrative", "layers")).presence)
      end

      # :running, :stalled (plus aucune activité : à relancer), :failed, :finished
      def status
        @status ||= if backbone.status == "finalized" then :finished
                    elsif %w[failed discarded].include?(backbone.status) || @run.status == "failed" then :failed
                    elsif last_activity_at < STALL.ago then :stalled
                    else :running
                    end
      end

      def finished? = status == :finished
      def stalled? = status == :stalled

      def phases
        @phases ||= begin
          list = [phase("profiles", "Fiches personnages", "character_profile", profile_calls, @run.chunks_expected)]
          if @layers.include?("events")
            list << phase("events", "Événements du récit (synopsis, puis chapitre par chapitre)", "narrative_extraction",
                          event_calls, totals[:events])
            list << phase("evidence", "Vérification sur le texte (citations exactes)", "narrative_verification",
                          calls("narrative_verification"), totals[:evidence])
          end
          list << phase("branches", "Embranchements du What If", "branches", branch_calls, 1) if @layers.include?("branches")
          states!(list)
        end
      end

      def percent
        return 100 if finished?

        total = phases.sum { |p| p.total.to_i * wall(p) }
        done = phases.sum { |p| [p.done, p.total.to_i].min * wall(p) }
        total.positive? ? (100.0 * done / total).round.clamp(1, 99) : 1
      end

      def current_phase = phases.find { |p| p.state == :current }

      def remaining_seconds
        return 0 if finished?

        phases.reject { |p| p.state == :done }.sum { |p| phase_seconds(p) }.round
      end

      def phase_seconds(phase) = phase.remaining * wall(phase)

      def elapsed_seconds = ((finished? ? last_activity_at : Time.current) - @run.started_at).to_i.clamp(0, 10.days.to_i)
      def last_activity_at = (@last_activity_at ||= [@run.started_at, run_calls.maximum(:updated_at)].compact.max)
      def spent_usd = run_calls.sum(:cost_usd)
      def calls_count = run_calls.count

      private

      def run_calls = LlmCall.where(pipeline_run_id: @run.id)
      def calls(purpose) = succeeded.count { |c| c.purpose == purpose }

      def succeeded
        @succeeded ||= run_calls.where(status: "succeeded").order(:id)
                                .select(:id, :purpose, :created_at, :updated_at, Arel.sql("request->>'prompt' AS prompt_text")).to_a
      end

      def profile_calls = calls("character_profile")
      def branch_calls = succeeded.count { |c| branch?(c) }
      def event_calls = succeeded.count { |c| c.purpose == "narrative_extraction" && !branch?(c) }
      def branch?(call) = call.purpose == "narrative_extraction" && call.prompt_text.to_s.start_with?(BRANCH_PROMPT)

      def phase(key, label, purpose, done, total)
        total = [total.to_i, done].max
        Phase.new(key: key, label: label, purpose: purpose, done: done, total: total)
      end

      # Étapes dans l'ordre : terminées tant qu'une étape suivante a commencé (relances comprises) ou que le
      # backbone est finalisé ; la première non terminée est en cours.
      def states!(list)
        current = false
        list.each_with_index do |p, i|
          later_started = list[(i + 1)..].any? { |q| q.done.positive? }
          p.state = if finished? || later_started || (p.total.positive? && p.done >= p.total) then :done
                    elsif current then :pending
                    else current = true
                         :current
                    end
          p.done = p.total if p.state == :done
        end
        list
      end

      # Secondes de traitement par appel, parallélisme compris : rythme mesuré sur l'étape (au moins 4 appels).
      def wall(phase)
        @wall ||= {}
        @wall[phase.key] ||= begin
          list = succeeded.select { |c| phase.key == "branches" ? branch?(c) : c.purpose == phase.purpose && !branch?(c) }
          if list.size >= 4
            [(list.last.updated_at - list.first.created_at) / list.size, 0.2].max
          else
            DEFAULT_WALL.fetch(phase.key == "branches" ? "branches" : phase.purpose) / RomanAi.config.narrative.concurrency
          end
        end
      end

      # Appels attendus des passes d'événements, calculés comme elles : mis en cache le temps de la construction.
      def totals
        @totals ||= Rails.cache.fetch("roman/backbone-progress/#{backbone.id}", expires_in: 6.hours) do
          material = StoryMaterial.new(backbone.graph_version)
          chapters = material.chapters
          macro = MacroPass.new(backbone, material, nil, ->(_m) {}).batches.size
          evidence = EvidencePass.new(backbone, material, nil, ->(_m) {})
          evidence_calls = chapters.sum { |c| evidence.send(:batches, material.passages(c)).size }
          { events: macro + chapters.count { |c| c.episodes.any? }, evidence: evidence_calls }
        end
      end
    end
  end
end
