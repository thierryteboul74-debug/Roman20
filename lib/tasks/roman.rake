namespace :roman do
  desc "Estime le volume d'appels et le coût du pipeline pour un PDF, SANS appel API (PDF=chemin)"
  task estimate: :environment do
    require Rails.root.join("lib/roman_pipeline/document_pipeline").to_s
    path = ENV.fetch("PDF")
    document = RomanPipeline::DocumentPipeline.build(path)
    chunks = RomanPipeline::Chunker.new.build_document(document[:cleaned_text], pages: document[:pages],
                                                                                sections: document[:sections])
    micro = chunks.select { |c| c[:level] == "micro" }
    gateway = Roman::Ai::Gateway.new(budget: nil, client: nil)
    settings = RomanAi.config
    embed_tokens = gateway.estimate_tokens(micro.sum("") { |c| c[:text] })
    system = Roman::KnowledgeGraph::Prompt.system(Predicate.active.order(:code).to_a)
    extraction_in = micro.sum { |c| gateway.estimate_tokens(system + c[:text]) + 30 }
    extraction_out = micro.size * 1200 # hypothèse moyenne (le plafond est max_output_tokens)
    embed_cost = AiBudget.cost_for(model: settings.embeddings.model, input_tokens: embed_tokens, output_tokens: 0)
    kg_cost = AiBudget.cost_for(model: settings.kg_extraction.model, input_tokens: extraction_in,
                                output_tokens: extraction_out)
    kg_max = AiBudget.cost_for(model: settings.kg_extraction.model, input_tokens: extraction_in,
                               output_tokens: micro.size * settings.kg_extraction.max_output_tokens)
    puts "#{document[:pages].size} pages, #{micro.size} micro-chunks"
    puts "Embeddings (#{settings.embeddings.model}) : #{(micro.size / settings.ingestion.embedding_batch_size.to_f).ceil} appels, " \
         "≈ #{embed_tokens} tokens, ≈ #{embed_cost} $"
    puts "Extraction KG (#{settings.kg_extraction.model}) : #{micro.size} appels, ≈ #{extraction_in} tokens en entrée, " \
         "≈ #{kg_cost} $ (plafond si toutes les sorties atteignent max_output_tokens : #{kg_max} $)"
    puts "Consolidation : déterministe, 0 $"
    sections = document[:sections].size
    sum = settings.summarization
    sum_in = gateway.estimate_tokens(document[:cleaned_text]) + (sections * 900)
    sum_cost = AiBudget.cost_for(model: sum.model, input_tokens: sum_in + (sections * 500),
                                 output_tokens: (sections * 600) + 1500)
    sum_max = AiBudget.cost_for(model: sum.model, input_tokens: sum_in + (sections * 500),
                                output_tokens: (sections * sum.chapter_max_output_tokens) + sum.book_max_output_tokens)
    puts "Résumés (#{sum.model}) : #{sections} chapitres + 1 synopsis, ≈ #{sum_cost} $ (plafond #{sum_max} $)"
    macros = chunks.select { |c| c[:level] == "macro" }
    macro_in = macros.sum { |c| gateway.estimate_tokens(Roman::Summaries::Prompt::MACRO_SYSTEM + c[:text]) }
    macro_cost = AiBudget.cost_for(model: sum.model, input_tokens: macro_in, output_tokens: macros.size * 350)
    macro_max = AiBudget.cost_for(model: sum.model, input_tokens: macro_in, output_tokens: macros.size * sum.macro_max_output_tokens)
    puts "Résumés d'épisodes (#{sum.model}) : #{macros.size} chunks macro, ≈ #{macro_cost} $ (plafond #{macro_max} $)"
    sum_cost += macro_cost
    sum_max += macro_max
    puts "TOTAL estimé ≈ #{(embed_cost + kg_cost + sum_cost).round(4)} $ (plafond #{(embed_cost + kg_max + sum_max).round(4)} $)"
  end

  desc "Pipeline complet sans intervention : PDF -> corpus -> embeddings -> graphe -> activation (BOOK_ID, PDF ; LIMIT, ACTIVATE=1 facultatifs)"
  task process: :environment do
    book = Book.find(ENV.fetch("BOOK_ID"))
    limit = ENV["LIMIT"]&.to_i
    result = Roman::Pipeline.process!(book: book, pdf_path: ENV.fetch("PDF"), extraction_limit: limit,
                                      activate: ENV["ACTIVATE"] == "1" ? :always : :auto,
                                      log: ->(message) { puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}" })
    puts "Résultat : #{result.status} (extractions restantes : #{result.remaining_extractions})"
    budget = AiBudget.current
    puts "Budget : dépensé #{budget.spent_usd} $, réservé #{budget.reserved_usd} $ / plafond #{budget.cap_usd} $"
  end
  desc "Vérifie les gardes d'immutabilité PostgreSQL (triggers présents et en ENABLE ALWAYS)"
  task integrity: :environment do
    problems = Roman::Integrity.problems
    if problems.empty?
      puts "OK : #{Roman::Integrity::PROTECTED_TABLES.size * 2} triggers d'immutabilité actifs (ENABLE ALWAYS)."
    else
      abort "ANOMALIES :\n  - #{problems.join("\n  - ")}"
    end
  end

  namespace :budget do
    desc "Affiche l'état du budget IA de la campagne"
    task status: :environment do
      budget = AiBudget.current
      puts "Budget #{budget.code} [#{budget.status}] : plafond #{budget.cap_usd} $ " \
           "(effectif #{budget.effective_cap.round(4)} $), " \
           "dépensé #{budget.spent_usd} $, réservé #{budget.reserved_usd} $"
    end

    desc "Rapproche les compteurs du budget et les dépenses enregistrées"
    task reconcile: :environment do
      budget = AiBudget.current
      stale = budget.spend_entries.where(status: "reserved")
                    .where(reserved_at: ...RomanAi.config.budget.stale_reservation_minutes.minutes.ago)
      stale.find_each(&:mark_unknown!)
      gaps = budget.reconciliation
      puts "#{stale.size} réservation(s) ancienne(s) passée(s) en unknown ; écarts : #{gaps}"
      abort "ÉCART DÉTECTÉ" unless gaps.values.all?(&:zero?)
    end
  end
end

# Transfert d'un livre DÉJÀ TRAITÉ entre bases (Roman::Transfer) : aucun appel IA, aucun coût.
namespace :roman do
  desc "Exporte un livre traité (corpus scellé, résumés, graphe actif) : BOOK_ID ; FILE facultatif"
  task export: :environment do
    book = Book.find(ENV.fetch("BOOK_ID"))
    file = ENV.fetch("FILE") do
      Rails.root.join("db/roman_exports/#{book.title.parameterize}.roman.json.gz").to_s
    end
    stats = Roman::Transfer::Exporter.call(book: book, path: file)
    puts "Export de « #{book.title} » : #{stats.except(:file, :bytes)}"
    puts "Fichier : #{stats[:file]} (#{(stats[:bytes] / 1024.0 / 1024).round(1)} Mo)"
  end

  desc "Importe un livre exporté par roman:export, sans appel IA : FILE ; BOOK_ID facultatif (sinon livre de même titre) ; ACTIVATE=1"
  task import: :environment do
    file = ENV.fetch("FILE")
    book = if ENV["BOOK_ID"].present?
             Book.find(ENV["BOOK_ID"])
           else
             title = JSON.parse(Zlib::GzipReader.open(file, &:read)).dig("source", "book_title")
             Book.find_by(title: title) or abort "Aucun livre « #{title} » dans cette base : préciser BOOK_ID."
           end
    stats = Roman::Transfer::Importer.call(path: file, book: book, activate: ENV["ACTIVATE"] == "1" ? :always : :auto,
                                           log: ->(message) { puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}" })
    puts "Import terminé : #{stats}"
  rescue Roman::Transfer::Error => e
    abort "Import refusé : #{e.message}"
  end
end
