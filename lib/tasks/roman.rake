namespace :roman do
  desc "Estime le volume d'appels et le coût du pipeline pour un PDF, SANS appel API (PDF=chemin)"
  task estimate: :environment do
    result = Roman::Estimator.call(ENV.fetch("PDF"))
    puts "#{result.pages} pages, #{result.chapters.size} sections, chunks : #{result.chunks}"
    result.steps.each do |step|
      puts "#{step.label} (#{step.model}) : #{step.calls} appels, ≈ #{step.input_tokens} tokens en entrée, " \
           "≈ #{step.cost_usd.round(6)} $ (plafond #{step.max_cost_usd.round(6)} $)"
    end
    puts "TOTAL estimé ≈ #{result.total_usd} $ (plafond #{result.max_usd} $)"
    audit = result.structure_audit
    source = result.structure_source == "outline" ? "signets du PDF" : "titres du texte"
    puts "Structure : #{RomanPipeline::StructureAudit::LEVEL_LABELS.fetch(audit.level)} (#{audit.score}/100), d'après les #{source}"
    audit.anomalies.each { |anomaly| puts "  - #{anomaly.message}" }
  end

  desc "Qualité du découpage structurel de chaque livre (dernière version de corpus), sans appel IA ; " \
       "les livres mal découpés en premier. BOOK_ID facultatif (détail des sections suspectes)"
  task structure_audit: :environment do
    books = ENV["BOOK_ID"] ? Book.where(id: ENV["BOOK_ID"]) : Book.all
    rows = books.filter_map do |book|
      corpus = book.corpus_versions.order(:version).last
      [book, corpus, Roman::CorpusReport.new(corpus).structure_audit] if corpus
    end
    rows.sort_by { |_, _, audit| audit.score }.each do |book, corpus, audit|
      label = RomanPipeline::StructureAudit::LEVEL_LABELS.fetch(audit.level)
      puts format("%3d/100  %-22s  %s (livre #%d, corpus v%d) : %d sections dont %d vides",
                  audit.score, label, book.title, book.id, corpus.version, audit.leaf_count, audit.stub_count)
      audit.anomalies.each { |anomaly| puts "         - #{anomaly.message}" }
      next unless ENV["BOOK_ID"]

      titles = corpus.chapters.pluck(:title)
      audit.flagged.sort.each { |index, reason| puts "         ##{index} #{titles[index]} → #{reason}" }
    end
  end

  desc "Pipeline complet sans intervention : PDF -> corpus -> embeddings -> graphe -> activation (BOOK_ID, PDF ; LIMIT, ACTIVATE=1 facultatifs)"
  task process: :environment do
    RomanTasks.run_jobs_inline!
    book = Book.find(ENV.fetch("BOOK_ID"))
    limit = ENV["LIMIT"]&.to_i
    result = Roman::Pipeline.process!(book: book, pdf_path: ENV.fetch("PDF"), extraction_limit: limit,
                                      activate: ENV["ACTIVATE"] == "1" ? :always : :auto,
                                      log: ->(message) { puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}" })
    puts "Résultat : #{result.status} (extractions restantes : #{result.remaining_extractions})"
    budget = AiBudget.current
    puts "Budget : dépensé #{budget.spent_usd} $, réservé #{budget.reserved_usd} $ / plafond #{budget.cap_usd} $"
  end
  desc "PAYANT : retraite un livre avec le pipeline ACTUEL (nouvelle version de corpus, graphe activé). " \
       "BOOK_ID=3 PDF=chemin [LIMIT=n]. Le PDF n'étant pas conservé, il faut fournir le même fichier source."
  task reprocess: :environment do
    RomanTasks.run_jobs_inline!
    book = Book.find(ENV.fetch("BOOK_ID"))
    corpus = book.corpus_versions.where.not(status: "failed").order(:version).last
    abort "Aucune version de corpus pour ce livre." unless corpus
    pdf = ENV.fetch("PDF") { abort "PDF=chemin requis : le PDF source n'est pas conservé après un traitement." }
    abort "La version #{corpus.version} vient déjà du pipeline actuel : rien à retraiter." unless corpus.outdated_pipeline?

    log = ->(message) { puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}" }
    log.call("Retraitement de « #{book.title} » (version #{corpus.version}, nettoyage #{corpus.cleaning_version || 'antérieur à /4'})")
    result = Roman::Pipeline.process!(book: book, pdf_path: pdf, extraction_limit: ENV["LIMIT"]&.to_i,
                                      activate: :always, reprocess: true, log: log)
    puts "Résultat : #{result.status} · corpus v#{result.corpus_version.version} · graphe #{result.graph_version.id} " \
         "(#{result.graph_version.activation_state}) · extractions restantes : #{result.remaining_extractions}"
    budget = AiBudget.current
    puts "Budget : dépensé #{budget.spent_usd} $, réservé #{budget.reserved_usd} $ / plafond #{budget.cap_usd} $"
  end

  desc "PAYANT (≈ 0,02 $ pour le roman pilote, ≈ 0,10 à 1 $ de plus avec les événements) : Narrative Backbone du " \
       "graphe actif, SANS retraiter le livre. BOOK_ID ; LAYERS=profiles,events,branches (défaut : narrative.layers ; " \
       "branches = embranchements du What If) ; ACTIVATE=1 pour remplacer le backbone actif. Idempotent : rien " \
       "n'est refait ni repayé (appels déjà faits rejoués par le cache)"
  task narrative: :environment do
    book = Book.find(ENV.fetch("BOOK_ID"))
    RomanTasks.narrative_build!(book, activate: ENV["ACTIVATE"] == "1" ? :always : :auto,
                                      layers: ENV["LAYERS"]&.split(","))
  end

  desc "PAYANT : Narrative Backbone de TOUS les livres qui ont un graphe actif (≈ 0,40 $ pour 14 livres)"
  task narrative_all: :environment do
    Book.joins(:graph_versions).merge(GraphVersion.active).order(:id).each do |book|
      RomanTasks.narrative_build!(book, activate: :auto)
    rescue StandardError => e
      puts "  ÉCHEC « #{book.title} » : #{e.class} #{e.message}"
    end
  end

desc "Gratuit : compare le registre des événements (backbone actif, ou BACKBONE_ID) au jeu de référence relu à la " \
     "main (config/narrative_benchmarks) ; BOOK_ID. Aide à la relecture humaine, aucun appel IA"
task narrative_check: :environment do
  book = Book.find(ENV.fetch("BOOK_ID"))
  backbone = ENV["BACKBONE_ID"] ? book.narrative_backbones.find(ENV["BACKBONE_ID"]) : book.active_narrative_backbone
  abort "« #{book.title} » n'a pas de backbone narratif." unless backbone
  report = Roman::Narrative::Benchmark.call(backbone)
  RomanTasks.print_benchmark(report)
rescue ArgumentError => e
  abort e.message
end

  desc "PAYANT (≈ 0,10 $ pour le roman pilote) : résumés de chapitres, d'épisodes et synopsis avec les prompts " \
       "ACTUELS (BOOK_ID). Les anciens résumés restent en base et servis tant que la nouvelle série est incomplète"
  task resummarize: :environment do
    book = Book.find(ENV.fetch("BOOK_ID"))
    corpus = book.active_graph_version&.corpus_version || abort("Aucun graphe actif pour ce livre.")
    log = ->(message) { puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}" }
    stats = Roman::Summaries::Summarizer.call(corpus, log: log)
    macros = Roman::Summaries::MacroSummarizer.call(corpus, log: log)
    log.call("Résumés : #{stats[:chapters]} chapitres, #{macros} épisodes, synopsis #{stats[:book]}")
  end

  desc "Supprime les PDF encore stockés (anciennes versions de corpus et fichiers temporaires de plus d'un jour). " \
       "Affiche seulement le bilan ; CONFIRM=1 pour supprimer"
  task purge_pdfs: :environment do
    result = Roman::PdfStorageCleanup.call(confirm: ENV["CONFIRM"] == "1")
    verb = result.deleted ? "supprimés" : "à supprimer (relancer avec CONFIRM=1)"
    puts "PDF des versions de corpus : #{result.attached} · fichiers temporaires abandonnés : #{result.temporary} · " \
         "#{ActiveSupport::NumberHelper.number_to_human_size(result.bytes)} #{verb}"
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

  desc "Étape 5.3 : précision du cache des réponses (reformulations et pièges) — PAYANT (≈ 0,01 $)"
  task cache_probe: :environment do
    book = Book.find(ENV.fetch("BOOK_ID"))
    user = User.find_by!(email: ENV.fetch("USER_EMAIL", "lucas@example.com"))
    chat = Chat.create!(book: book, user: user, title: "Mesure du cache (étape 5.3)")
    report = Roman::Rag::CacheProbe.new(book, chat: chat).call(
      Rails.root.join(ENV.fetch("PAIRS", "evaluation/cache_pairs_tour_du_monde_v1.yml")),
      Rails.root.join("evaluation/questions_tour_du_monde_v1.yml")
    )
    report[:cost_usd] = AiSpendEntry.where(chat_id: chat.id).sum(:actual_usd).to_f
    path = Rails.root.join("evaluation/results/cache_probe_#{Time.current.strftime('%Y%m%d_%H%M%S')}.json")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, JSON.pretty_generate(report))
    puts JSON.pretty_generate(report[:summary]), "Coût : #{report[:cost_usd].round(5)} $ · détail : #{path}"
  end

  desc "Persona Auteur : intentions déduites du texte (evaluation/author_intentions_*.yml) — PAYANT (≈ 0,02 $)"
  task author_eval: :environment do
    book = Book.find(ENV.fetch("BOOK_ID"))
    user = User.find_by!(email: ENV.fetch("USER_EMAIL", "lucas@example.com"))
    spec = YAML.load_file(Rails.root.join(ENV.fetch("QUESTIONS", "evaluation/author_intentions_tour_du_monde_v1.yml")))
    ids = ENV["IDS"].to_s.split(",").presence
    persona = { "persona" => Roman::Rag::Perspective.setup_value("author"), "spoiler_guard" => false }
    chats = []
    results = spec["questions"].select { |q| ids.nil? || ids.include?(q["id"]) }.map do |item|
      # Conversation neuve, recalcul forcé : on évalue le prompt actuel, pas une réponse conservée
      chat = Chat.create!(book: book, user: user, title: "Évaluation Auteur #{item['id']}", setup: persona)
      chats << chat
      answerer = Roman::Rag::Answerer.new(chat)
      answer = answerer.call(item["question"], fresh: true)
      payload = answerer.last_payload || {}
      puts "\n[#{item['id']}] (#{item['family']}) #{item['question']}\n#{answer.content}"
      item.merge("answer" => answer.content, "profile" => payload.dig("analysis", "profile"),
                 "passages" => Array(payload["passages"]).map { |p| p.slice("label", "chapter", "rerank") },
                 "summaries" => Array(payload["summaries"]).pluck("label"))
    end
    report = { book: book.title, prompt_sha256: Roman::Rag::Answerer.prompt_sha256(Roman::Rag::Perspective.new(kind: "author")),
               measured_at: Time.current, cost_usd: AiSpendEntry.where(chat_id: chats.map(&:id)).sum(:actual_usd).to_f,
               results: results }
    path = Rails.root.join("evaluation/results/author_eval_#{Time.current.strftime('%Y%m%d_%H%M%S')}.json")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, JSON.pretty_generate(report))
    puts "\nCoût : #{report[:cost_usd].round(5)} $ · détail (à noter avec la grille du fichier de questions) : #{path}"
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
  desc "Exporte un livre traité (corpus scellé, résumés en service, graphe et backbone actifs) : BOOK_ID ; FILE " \
       "facultatif (défaut tmp/roman_exports, hors git : le dépôt est public, les exports se transmettent en privé)"
  task export: :environment do
    book = Book.find(ENV.fetch("BOOK_ID"))
    file = ENV.fetch("FILE") do
      Rails.root.join("tmp/roman_exports", Roman::Transfer.filename(book)).to_s
    end
    stats = Roman::Transfer::Exporter.call(book: book, path: file)
    puts "Export de « #{book.title} » : #{stats.except(:file, :bytes)}"
    puts "Fichier : #{stats[:file]} (#{(stats[:bytes] / 1024.0 / 1024).round(1)} Mo)"
  end

  desc "Exporte TOUS les livres qui ont un graphe actif finalisé : DIR facultatif (défaut tmp/roman_exports, hors git)"
  task export_all: :environment do
    dir = ENV.fetch("DIR", Rails.root.join("tmp/roman_exports").to_s)
    books = Book.joins(:active_graph_version).where(graph_versions: { status: "finalized" }).order(:id)
    total = books.sum do |book|
      stats = Roman::Transfer::Exporter.call(book: book, path: File.join(dir, Roman::Transfer.filename(book)))
      puts "#{book.title} : #{(stats[:bytes] / 1024.0 / 1024).round(1)} Mo"
      stats[:bytes]
    end
    puts "#{books.size} livre(s) exporté(s) dans #{dir} (#{(total / 1024.0 / 1024).round(1)} Mo)"
  end

  desc "Importe (ou complète) un livre exporté par roman:export, sans appel IA : FILE ; BOOK_ID facultatif " \
       "(sinon livre du même PDF ou de même titre, créé s'il manque) ; ACTIVATE=1"
  task import: :environment do
    file = ENV.fetch("FILE")
    stats = Roman::Transfer::Receiver.call(path: file, book_id: ENV["BOOK_ID"],
                                           activate: ENV["ACTIVATE"] == "1" ? :always : :auto,
                                           log: ->(message) { puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}" })
    puts "Import terminé : #{stats}"
  rescue Roman::Transfer::UpToDate => e
    puts "Rien à importer : #{e.message}"
  rescue Roman::Transfer::Error => e
    abort "Import refusé : #{e.message}"
  end

  desc "DANGER (remise à zéro, phase MVP) : supprime TOUS les livres de cette base et ce qui en dépend " \
       "(conversations, explorations, corpus, graphes, fiches) ; comptes et budget IA conservés. " \
       "Bilan seul par défaut ; CONFIRM=1 pour supprimer ; EXCEPT=id,id pour garder des livres"
  task purge_all_books: :environment do
    human = ->(bytes) { ActiveSupport::NumberHelper.number_to_human_size(bytes, precision: 3) }
    except = ENV.fetch("EXCEPT", "").split(",")
    books = Roman::CatalogReset.books(except: except)
    footprint = Roman::DatabaseFootprint.call
    puts "Base : #{human.call(footprint.database_bytes)} sur #{human.call(footprint.cap_bytes)}"
    puts "#{books.size} livre(s) à supprimer#{" (gardés : #{except.join(', ')})" if except.any?} :"
    books.includes(:users_books, :chats).each do |book|
      line = footprint.line_for(book)
      puts "  ##{book.id} #{book.title} — #{human.call(line&.total_bytes.to_i)}, #{book.users_books.size} lecteur(s), " \
           "#{book.chats.size} conversation(s)"
    end
    next puts("Bilan seulement : relancer avec CONFIRM=1 pour supprimer.") unless ENV["CONFIRM"] == "1"

    result = Roman::CatalogReset.call(except: except, log: ->(message) { puts "  #{message}" })
    puts "#{result.deleted.size} livre(s) supprimé(s), #{result.skipped.size} ignoré(s). " \
         "Base : #{human.call(Roman::DatabaseFootprint.call.database_bytes)}."
    puts "La place libérée est réutilisée par PostgreSQL ; pour la rendre à l'hébergeur (taille mesurée par Heroku) : " \
         "heroku pg:psql -c 'VACUUM FULL'"
  end

  desc "Importe tous les exports d'un dossier (DIR, défaut tmp/roman_exports) ; les livres déjà à jour sont ignorés, " \
       "les autres déjà importés sont complétés (résumés, fiches personnages)"
  task import_all: :environment do
    dir = ENV.fetch("DIR", Rails.root.join("tmp/roman_exports").to_s)
    files = Dir[File.join(dir, "*.roman.json.gz")].sort
    abort "Aucun fichier *.roman.json.gz dans #{dir}" if files.empty?
    failures = files.count do |file|
      stats = Roman::Transfer::Receiver.call(path: file)
      puts "OK      #{stats[:book]} (#{stats[:mode]} : #{stats[:entities]} entités, #{stats[:relations]} relations, " \
           "#{stats[:character_profiles]} fiches, #{stats[:narrative_events]} événements)"
      false
    rescue Roman::Transfer::UpToDate => e
      puts "À JOUR  #{File.basename(file)} : #{e.message}"
      false
    rescue Roman::Transfer::Error => e
      puts "REFUSÉ  #{File.basename(file)} : #{e.message}"
      true
    end
    puts "#{files.size} fichier(s) traité(s), #{failures} échec(s)"
    abort if failures.positive?
  end
end

# Tâches en console : un job programmé par le pipeline (Roman::BuildBackboneJob) s'exécute dans le processus de la
# tâche, au lieu d'être perdu à sa sortie (adaptateur :async du développement). Sans effet avec solid_queue.
module RomanTasks
  module_function

  def run_jobs_inline!
    ActiveJob::Base.queue_adapter = :inline if ActiveJob::Base.queue_adapter.is_a?(ActiveJob::QueueAdapters::AsyncAdapter)
  end

  def print_benchmark(report)
    backbone = report.backbone
    puts "« #{backbone.book.title} », backbone v#{backbone.version} (#{backbone.activation_state}, " \
         "#{backbone.narrative_events.count} événements)"
    puts "Référence : #{report.path.relative_path_from(Rails.root)}"
    puts "\nÉvénements de référence : #{report.found}/#{report.events.size} retrouvés : #{report.count(:verified)} " \
         "confirmés par une citation, #{report.count(:unproven)} sans citation, #{report.count(:mentioned)} " \
         "seulement dans la description d'un événement (à relire)"
    marks = { verified: "OK     ", unproven: "SANS C.", mentioned: "DESCR. ", missing: "MANQUE " }
    report.events.each do |result|
      puts "  #{marks.fetch(result.status)} #{result.id.ljust(4)} #{result.label}"
      puts "                 -> #{benchmark_event(result.event)}" if result.event
    end
    puts "\nContrôles : #{report.checks.size - report.failed_checks.size}/#{report.checks.size} réussis"
    report.checks.each do |check|
      puts "  #{check.ok ? 'OK     ' : 'ÉCHEC  '} #{check.id} : #{check.label}"
      puts "                 #{check.detail}" if check.detail
      check.events.each { |event| puts "                 -> #{benchmark_event(event)}" } unless check.ok
    end
  end

  def benchmark_event(event)
    quote = event.narrative_evidences.min_by(&:start_char)&.quote
    "[ch. #{event.chapter.position}, récit #{event.narrative_order}, histoire #{event.story_order}] " \
      "#{event.title} (#{event.validation_status})#{" « #{quote.squish.truncate(110)} »" if quote}"
  end

  def narrative_build!(book, activate:, layers: nil)
    graph = book.active_graph_version || abort("« #{book.title} » n'a pas de graphe actif.")
    log = ->(message) { puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}" }
    log.call("« #{book.title} » (livre ##{book.id}, graphe #{graph.id})")
    backbone = Roman::Narrative::Builder.call(graph, activate: activate, layers: layers, log: log)
    events = backbone.stats["events"]
    log.call("Fiches : #{backbone.character_profiles.count}#{" ; événements : #{events}" if events} ; " \
             "budget dépensé #{AiBudget.current.spent_usd} $")
  end
end

# Genres des livres pour les filtres de la bibliothèque (Roman::Catalog::GenreClassifier), à partir des
# synopsis déjà en base : aucun retraitement, un petit appel IA par livre classé.
namespace :roman do
  namespace :catalog do
    desc "Attribue des genres aux livres traités qui n'en ont pas (genres de l'admin préservés) ; " \
         "BOOK_ID facultatif ; FORCE=1 pour reclasser ; supprime le genre « Classique », retiré de la liste"
    task classify_genres: :environment do
      if (classique = Genre.find_by(name: "Classique"))
        puts "Genre « Classique » supprimé (#{classique.books.count} livre(s) concerné(s))"
        classique.destroy!
      end

      books = ENV["BOOK_ID"] ? Book.where(id: ENV["BOOK_ID"]) : Book.order(:id)
      books.find_each do |book|
        names = Roman::Catalog::GenreClassifier.call(book, force: ENV["FORCE"] == "1")
        current = book.reload.genres.map(&:name).join(", ")
        puts "#{book.id} #{book.title} : #{names ? "classé → #{current}" : "inchangé (#{current.presence || 'aucun synopsis'})"}"
      rescue StandardError => e
        puts "#{book.id} #{book.title} : ÉCHEC #{e.message}"
      end
    end
  end
end
