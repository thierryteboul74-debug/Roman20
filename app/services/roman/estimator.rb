# Roman 2.0 : analyse GRATUITE d'un PDF avant traitement (aucun appel IA).
# Extraction, nettoyage et découpage sont faits localement (lib/roman_pipeline) ; le volume d'appels et
# le coût sont ESTIMÉS à partir des tarifs de config/roman_ai.yml. Utilisé par `roman:estimate` et par
# l'écran de contrôle de l'import (corpus_versions#preview).
module Roman
  class Estimator
    Step = Struct.new(:label, :model, :calls, :input_tokens, :cost_usd, :max_cost_usd, :duration_s, keyword_init: true)
    Result = Struct.new(:pages, :chapters, :chunks, :chunk_stats, :steps, :sha256, :structure_audit, :structure_source,
                        keyword_init: true) do
      def total_usd = steps.sum(&:cost_usd).round(4)
      def max_usd = steps.sum(&:max_cost_usd).round(4)
      # Durée murale estimée (appels parallèles compris) + extraction et découpage locaux.
      def total_duration_s = steps.sum { |s| s.duration_s.to_i } + Roman::DurationModel::INGESTION_SECONDS
    end

    EXTRACTION_OUTPUT_GUESS = 1200 # tokens de sortie moyens par extraction (le plafond est max_output_tokens)

    def self.call(pdf_path) = new(pdf_path).call

    def initialize(pdf_path)
      @pdf_path = pdf_path.to_s
      @gateway = Roman::Ai::Gateway.new(budget: nil, client: nil)
      @settings = RomanAi.config
    end

    def call
      document = RomanPipeline::DocumentPipeline.build(@pdf_path)
      chunks = RomanPipeline::Chunker.new.build_document(document[:cleaned_text], pages: document[:pages],
                                                                                  sections: document[:sections])
      by_level = chunks.group_by { |c| c[:level] }
      chapters = document[:sections].map do |s|
        { title: s[:title].to_s, kind: (s[:kind] || :chapter).to_s, parent_index: s[:parent_index],
          has_body: s[:has_body] != false, chars: s[:canonical_end_char] - s[:canonical_start_char],
          preamble: s[:title] == Chapter::PREAMBLE_TITLE, paratext: s[:paratext] == true }
      end
      Result.new(
        pages: document[:pages].size, sha256: Digest::SHA256.file(@pdf_path).hexdigest,
        chapters: chapters, structure_audit: RomanPipeline::StructureAudit.call(chapters),
        structure_source: document[:structure_source],
        chunks: Chunk::LEVELS.index_with { |level| Array(by_level[level]).size },
        chunk_stats: Chunk::LEVELS.index_with { |level| stats(Array(by_level[level]).map { |c| c[:text].length }) },
        steps: [embeddings(by_level["micro"].to_a), extraction(by_level["micro"].to_a),
                summaries(document), macro_summaries(by_level["macro"].to_a),
                Step.new(label: "Consolidation du graphe (déterministe)", model: "—", calls: 0, input_tokens: 0,
                         cost_usd: 0, max_cost_usd: 0, duration_s: 2)]
      )
    end

    private

    def tokens(text) = @gateway.estimate_tokens(text)

    def cost(model, input, output) = AiBudget.cost_for(model: model, input_tokens: input, output_tokens: output)

    def stats(lengths)
      return { min: 0, avg: 0, max: 0 } if lengths.empty?

      { min: lengths.min, avg: (lengths.sum / lengths.size.to_f).round, max: lengths.max }
    end

    def embeddings(micro)
      model = @settings.embeddings.model
      input = tokens(micro.sum("") { |c| c[:text] })
      value = cost(model, input, 0)
      calls = (micro.size / @settings.ingestion.embedding_batch_size.to_f).ceil
      Step.new(label: "Embeddings des micro-chunks", model: model, input_tokens: input, cost_usd: value, max_cost_usd: value,
               calls: calls, duration_s: DurationModel.seconds_for("embedding", calls))
    end

    def extraction(micro)
      kg = @settings.kg_extraction
      system = Roman::KnowledgeGraph::Prompt.system(Predicate.active.order(:code).to_a)
      input = micro.sum { |c| tokens(system + c[:text]) + 30 }
      Step.new(label: "Extraction du Knowledge Graph (1 appel par micro-chunk)", model: kg.model, calls: micro.size,
               input_tokens: input, cost_usd: cost(kg.model, input, micro.size * EXTRACTION_OUTPUT_GUESS),
               max_cost_usd: cost(kg.model, input, micro.size * kg.max_output_tokens),
               duration_s: DurationModel.seconds_for("kg_extraction", micro.size))
    end

    def summaries(document)
      sum = @settings.summarization
      # Le paratexte d'édition n'est pas résumé (Summarizer : résumé vide, sans appel IA).
      sections = document[:sections].count { |s| !s[:paratext] }
      input = tokens(document[:cleaned_text]) + (sections * 900) + (sections * 500)
      Step.new(label: "Résumés des chapitres + synopsis", model: sum.model, calls: sections + 1, input_tokens: input,
               cost_usd: cost(sum.model, input, (sections * 600) + 1500),
               max_cost_usd: cost(sum.model, input, (sections * sum.chapter_max_output_tokens) + sum.book_max_output_tokens),
               duration_s: DurationModel.seconds_for("summary", sections + 1))
    end

    def macro_summaries(macros)
      sum = @settings.summarization
      input = macros.sum { |c| tokens(Roman::Summaries::Prompt::MACRO_SYSTEM + c[:text]) }
      Step.new(label: "Résumés des épisodes (chunks macro)", model: sum.model, calls: macros.size, input_tokens: input,
               cost_usd: cost(sum.model, input, macros.size * 350),
               max_cost_usd: cost(sum.model, input, macros.size * sum.macro_max_output_tokens),
               duration_s: DurationModel.seconds_for("summary", macros.size))
    end
  end
end
