# Roman 2.0 : état et mesures de CHAQUE étape du pipeline pour une version de corpus (écran de contrôle).
# Lecture seule, aucun appel IA. Statuts d'étape : done, running, partial, pending, failed.
module Roman
  class CorpusReport
    Step = Struct.new(:key, :label, :status, :summary, keyword_init: true)

    STEP_LABELS = {
      "pdf" => "1. PDF source", "nettoyage" => "2. Extraction et nettoyage", "structure" => "3. Structure",
      "chunks" => "4. Découpage en chunks", "embeddings" => "5. Embeddings", "resumes" => "6. Résumés",
      "graphe" => "7. Knowledge Graph", "tracabilite" => "8. Traçabilité et coûts"
    }.freeze

    attr_reader :corpus

    def initialize(corpus)
      @corpus = corpus
    end

    ACTIVITY_WINDOW = 2.minutes # sans écriture depuis ce délai, un traitement inachevé est « en pause »

    # Un traitement tourne-t-il en ce moment (écritures récentes) ? La page se rafraîchit alors toute seule.
    def running?
      return @running if defined?(@running)

      since = ACTIVITY_WINDOW.ago
      @running = corpus.updated_at > since || calls.where(updated_at: since..).exists? ||
                 corpus.chunks.where(updated_at: since..).exists? ||
                 corpus.corpus_summaries.where(created_at: since..).exists? ||
                 ChunkExtraction.where(corpus_version_id: corpus.id, updated_at: since..).exists?
    end

    # Traitement inachevé et arrêté (essai partiel, erreur, budget) : il peut être repris.
    def resumable?
      !running? && (CorpusVersion::OPEN_STATUSES.include?(corpus.status) ||
                    graphs.empty? || graphs.any? { |g| %w[building consolidating].include?(g.status) } ||
                    summaries_status != :done)
    end

    def steps
      @steps ||= [
        Step.new(key: "pdf", status: :done, summary: "#{corpus.source_filename} · PDF non conservé"),
        Step.new(key: "nettoyage", status: corpus.content.present? ? :done : corpus_status_step,
                 summary: corpus.content.present? ? "#{number(corpus.content.length)} caractères de texte nettoyé" : "en attente"),
        Step.new(key: "structure", status: chapters_count.positive? ? :done : corpus_status_step,
                 summary: structure_summary),
        Step.new(key: "chunks", status: chunk_counts.values.sum.positive? ? :done : corpus_status_step,
                 summary: Chunk::LEVELS.map { |l| "#{chunk_counts[l].to_i} #{l}" }.join(" · ")),
        Step.new(key: "embeddings", status: embeddings_status,
                 summary: "#{embedded}/#{chunk_counts['micro'].to_i} micro-chunks vectorisés"),
        Step.new(key: "resumes", status: summaries_status, summary: summaries_summary),
        Step.new(key: "graphe", status: graph_status, summary: graph_summary),
        Step.new(key: "tracabilite", status: :done,
                 summary: "#{corpus.pipeline_runs.count} runs · #{number(calls.count)} appels IA · #{format_usd(calls.sum(:cost_usd))}")
      ].each { |step| step.label = STEP_LABELS.fetch(step.key) }
    end

    # ---------- Mesures détaillées (pages d'étape) ----------
    def chapters_count = (@chapters_count ||= corpus.chapters.count)
    def parts_count = (@parts_count ||= corpus.chapters.parts.count)
    def preamble_count = corpus.chapters.where(title: Chapter::PREAMBLE_TITLE).count

    def structure_summary
      details = []
      details << "#{parts_count} parties" if parts_count.positive?
      details << "#{preamble_count} préambule"
      summary = "#{chapters_count} sections (dont #{details.join(', ')})"
      return summary if chapters_count.zero? || structure_audit.good?

      "#{summary} · #{RomanPipeline::StructureAudit::LEVEL_LABELS.fetch(structure_audit.level).downcase}"
    end

    # Qualité du découpage structurel (lib/roman_pipeline/structure_audit.rb), calculée sur les chapitres en base.
    def structure_audit
      @structure_audit ||= begin
        chapters = corpus.chapters.order(:position).pluck(:id, :title, :kind, :start_char, :end_char, :parent_id)
        positions = chapters.each_with_index.to_h { |(id, *), index| [id, index] }
        RomanPipeline::StructureAudit.call(chapters.map do |_id, title, kind, start_char, end_char, parent_id|
          { title: title, kind: kind, chars: end_char - start_char, parent_index: positions[parent_id],
            preamble: title == Chapter::PREAMBLE_TITLE,
            paratext: kind == "chapter" && RomanPipeline::StructureParser.edition_matter_title?(title) }
        end)
      end
    end
    def chunk_counts = (@chunk_counts ||= corpus.chunks.group(:level).count)
    def embedded = (@embedded ||= corpus.chunks.micro.where.not(embedding: nil).count)
    def calls = LlmCall.where(corpus_version_id: corpus.id)
    def graphs = (@graphs ||= corpus.graph_versions.order(:id).to_a)
    def graph = (@graph ||= graphs.find { |g| g.activation_state == "active" } || graphs.last)

    # Longueur (caractères) et tokens par niveau : min / moyenne / max.
    def chunk_stats
      corpus.chunks.group(:level)
            .pluck(:level, Arel.sql("MIN(char_length(content))"), Arel.sql("ROUND(AVG(char_length(content)))"),
                   Arel.sql("MAX(char_length(content))"), Arel.sql("ROUND(AVG(token_count))"))
            .to_h { |level, *values| [level, %i[min avg max tokens].zip(values.map(&:to_i)).to_h] }
    end

    # Appels IA agrégés par run et par usage : nombre, rejoués (cache), tokens, coût, durée moyenne.
    def calls_by_run
      calls.group(:pipeline_run_id, :purpose, :status)
           .pluck(:pipeline_run_id, :purpose, :status, Arel.sql("COUNT(*)"),
                  Arel.sql("COUNT(*) FILTER (WHERE finish_reason = 'replayed')"),
                  Arel.sql("COALESCE(SUM(input_tokens), 0)"), Arel.sql("COALESCE(SUM(output_tokens), 0)"),
                  Arel.sql("COALESCE(SUM(cost_usd), 0)"), Arel.sql("ROUND(AVG(duration_ms))"))
           .map { |run_id, purpose, status, count, replayed, input, output, cost, ms|
             { run_id: run_id, purpose: purpose, status: status, count: count, replayed: replayed,
               input_tokens: input, output_tokens: output, cost_usd: cost, avg_ms: ms.to_i }
           }
    end

    def summary_counts = (@summary_counts ||= corpus.corpus_summaries.group(:level).count)
    def macro_count = chunk_counts["macro"].to_i

    def extraction_counts(graph_version) = graph_version.chunk_extractions.group(:status).count

    # Taille lisible en français (l'application n'a pas de locale :fr).
    def human_size(bytes)
      return "#{bytes} o" if bytes < 1024

      kb = bytes / 1024.0
      kb < 1024 ? "#{kb.round} Ko" : "#{(kb / 1024).round(1).to_s.tr('.', ',')} Mo"
    end
    def number(value) = ActiveSupport::NumberHelper.number_to_delimited(value.to_i, delimiter: " ")
    def format_usd(value) = "#{value.to_f.round(4)} $"

    private

    def corpus_status_step
      return :failed if corpus.status == "failed"
      return :pending unless CorpusVersion::OPEN_STATUSES.include?(corpus.status)

      running? ? :running : :partial
    end

    def embeddings_status
      total = chunk_counts["micro"].to_i
      return corpus_status_step if total.zero?
      return :done if embedded == total

      return :failed if corpus.status == "failed"

      running? ? :running : :partial
    end

    def summaries_status
      expected = chapters_count + macro_count + 1
      done = summary_counts.values.sum
      return :pending if done.zero? && corpus.status != "sealed"
      return :done if summary_counts["chapter"].to_i >= chapters_count && summary_counts["book"].to_i >= 1 &&
                      summary_counts["macro"].to_i >= macro_count
      return :running if running? && corpus.pipeline_runs.where(kind: "summarization", status: "running").exists?

      done.positive? || expected.positive? ? :partial : :pending
    end

    def summaries_summary
      "#{summary_counts['chapter'].to_i}/#{chapters_count} chapitres · #{summary_counts['macro'].to_i}/#{macro_count} épisodes · " \
        "synopsis #{summary_counts['book'].to_i.positive? ? 'oui' : 'non'}"
    end

    def graph_status
      return :pending unless graph
      return :failed if graph.status == "failed"
      return :done if graph.status == "finalized"

      running? ? :running : :partial
    end

    def graph_summary
      return "aucun graphe" unless graph

      "graphe ##{graph.id} #{graph.status}/#{graph.activation_state} · #{number(graph.entities.count)} entités · " \
        "#{number(graph.relations.count)} relations"
    end
  end
end
