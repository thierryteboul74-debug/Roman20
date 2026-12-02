# Roman 2.0 : suivi EN DIRECT d'un traitement (panneau rafraîchi toutes les 5 s sur la page du corpus).
# Lecture seule, aucun appel IA. Les phases suivent l'ordre de Roman::Pipeline :
#   texte et découpage -> embeddings -> résumés -> extraction du graphe -> consolidation et activation.
# Temps restant = appels restants × durée murale par appel, mesurée sur les dernières minutes de CE
# traitement (rythme réel) ou, à défaut, tirée de l'historique (Roman::DurationModel).
module Roman
  class ProgressReport
    Phase = Struct.new(:key, :label, :purpose, :done, :total, :state, keyword_init: true) do
      def percent = total.to_i.positive? ? (100.0 * done / total).round.clamp(0, 100) : nil
      def remaining = [total.to_i - done.to_i, 0].max
    end

    RATE_WINDOW = 3.minutes # rythme réel mesuré sur cette fenêtre
    SESSION_GAP = 5.minutes # au-delà, deux runs successifs appartiennent à deux lancements distincts

    attr_reader :corpus, :report

    def initialize(corpus, report: CorpusReport.new(corpus))
      @corpus = corpus
      @report = report
    end

    # :finished (toutes les phases faites), :running (écritures récentes), :failed, :paused (reprise possible)
    def status
      @status ||= if phases.all? { |p| p.state == :done } then :finished
                  elsif report.running? then :running
                  elsif failed_run then :failed
                  else :paused
                  end
    end

    def finished? = status == :finished

    def phases
      @phases ||= build_phases.tap do |list|
        current = list.find { |p| p.state != :done }
        current.state = :current if current
      end
    end

    def current_phase = phases.find { |p| p.state == :current }

    # Secondes restantes estimées ; nil si inconnu (avant le découpage, le volume n'est pas encore connu).
    def remaining_seconds
      return 0 if finished?
      return nil if phases.first.state == :current

      phases.reject { |p| p.state == :done }.sum { |phase| phase_seconds(phase) }
    end

    # Début du lancement en cours (runs enchaînés sans interruption de plus de SESSION_GAP).
    def started_at
      @started_at ||= begin
        runs = corpus.pipeline_runs.order(:started_at).to_a
        start = runs.last&.started_at || corpus.created_at
        runs.reverse.each_cons(2) do |later, earlier|
          break if earlier.finished_at && later.started_at - earlier.finished_at > SESSION_GAP

          start = earlier.started_at
        end
        start
      end
    end

    def elapsed_seconds = ((finished? ? last_activity_at : Time.current) - started_at).to_i.clamp(0, 10.days.to_i)

    def last_activity_at
      @last_activity_at ||= [corpus.updated_at, report.calls.maximum(:updated_at),
                             corpus.pipeline_runs.maximum(:updated_at)].compact.max
    end

    def spent_usd = report.calls.where(created_at: started_at..).sum(:cost_usd)
    def calls_count = report.calls.where(created_at: started_at..).count
    def recent_calls(limit = 8) = report.calls.order(created_at: :desc).limit(limit).to_a

    # Run en échec ou en pause (budget, erreur) le plus récent : message affiché avec la reprise.
    def failed_run
      return @failed_run if defined?(@failed_run)

      last = corpus.pipeline_runs.order(:started_at).last
      @failed_run = last if last && %w[failed paused cancelled].include?(last.status)
    end

    def problem_message
      return unless (run = failed_run)

      run.error_message.presence || { "budget" => "Budget IA atteint.", "manual" => "Mis en pause.",
                                      "error" => "Erreur pendant le traitement." }.fetch(run.pause_reason.to_s, run.status)
    end

    # Durée murale par appel pour une phase : rythme réel récent de CE corpus, sinon l'historique.
    def wall_seconds_per_call(purpose)
      @wall ||= {}
      @wall[purpose] ||= measured_rate(purpose) || DurationModel.wall_seconds_per_call(purpose)
    end

    # Secondes restantes estimées pour une phase.
    def phase_seconds(phase)
      case phase.key
      when "texte" then DurationModel::INGESTION_SECONDS
      when "finalisation" then 5
      when "embeddings"
        (phase.remaining / RomanAi.config.ingestion.embedding_batch_size.to_f).ceil * wall_seconds_per_call("embedding")
      else phase.remaining * wall_seconds_per_call(phase.purpose)
      end.round
    end

    private

    def build_phases
      micro = report.chunk_counts["micro"].to_i
      chunked = !%w[importing chunking].include?(corpus.status)
      graph = current_graph
      expected_summaries = report.chapters_count + report.macro_count + 1
      batch = RomanAi.config.ingestion.embedding_batch_size
      [
        Phase.new(key: "texte", label: "Extraction du texte et découpage", done: chunked ? 1 : 0, total: 1,
                  state: chunked ? :done : :pending),
        Phase.new(key: "embeddings", label: "Embeddings (#{batch} passages par appel)", purpose: "embedding",
                  done: report.embedded, total: micro, state: corpus.status == "sealed" ? :done : :pending),
        Phase.new(key: "resumes", label: "Résumés des chapitres, des épisodes et synopsis", purpose: "summary",
                  done: [report.summary_counts.values.sum, expected_summaries].min, total: expected_summaries,
                  state: chunked && report.summary_counts.values.sum >= expected_summaries ? :done : :pending),
        Phase.new(key: "graphe", label: "Extraction du Knowledge Graph (1 appel par micro-chunk)", purpose: "kg_extraction",
                  done: graph ? graph.chunk_extractions.where(status: "succeeded").count : 0,
                  total: graph&.pipeline_run&.chunks_expected || micro,
                  state: graph && graph.status != "building" ? :done : :pending),
        Phase.new(key: "finalisation", label: "Consolidation (sans IA) et activation du graphe", done: graph&.status == "finalized" ? 1 : 0,
                  total: 1, state: graph&.status == "finalized" ? :done : :pending)
      ]
    end

    # Le graphe en construction s'il y en a un, sinon le graphe actif ou le dernier.
    def current_graph
      report.graphs.reverse.find { |g| %w[building consolidating].include?(g.status) } || report.graph
    end

    # Rythme réel : temps écoulé / appels payés sur la fenêtre récente (au moins 4 appels).
    def measured_rate(purpose)
      since = RATE_WINDOW.ago
      scope = report.calls.where(purpose: purpose, created_at: since..).where("finish_reason IS DISTINCT FROM 'replayed'")
      count = scope.count
      return if count < 4

      span = Time.current - scope.minimum(:created_at)
      span.positive? ? span / count : nil
    end
  end
end
