require "test_helper"

# Banc d'essai du registre des événements (WI-1b) : un jeu de référence relu à la main retrouve les événements par
# chapitre et par motifs, jamais par identifiant local. Aucun appel IA (FakeAiClient construit le registre).
class Roman::NarrativeBenchmarkTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @backbone = Roman::Narrative::Builder.call(@book.active_graph_version, layers: %w[profiles events])
    @path = Rails.root.join("tmp/narrative_benchmark_#{SecureRandom.hex(4)}.yml")
    # Registre du mini-livre : ch. 0 « Fogg et Passepartout quittent Londres », « Mr. Fogg arrive à Suez » ;
    # ch. 1 « Fogg et Passepartout quittent Londres », « Fix suit Fogg et Passepartout » (corrigé : « Fix les suit. »).
  end

  teardown { FileUtils.rm_f(@path) }

  def benchmark(reference)
    File.write(@path, reference.deep_stringify_keys.to_yaml)
    Roman::Narrative::Benchmark.call(@backbone, path: @path)
  end

  def reference(checks = [])
    { events: [
      { id: "D", label: "départ", chapters: [0, 1], all: %w[quitt londres] },
      { id: "S", label: "arrivée", chapters: [0], all: %w[suez], none: %w[quitt] },
      { id: "F", label: "filature (description seulement)", chapters: [1], all: %w[fix les] },
      { id: "K", label: "absent du registre", chapters: [0, 1], all: %w[elephant|kiouni] }
    ], checks: checks }
  end

  test "événements retrouvés sans identifiant local : titre, description seulement, absent" do
    report = benchmark(reference)
    found = report.events.index_by(&:id)
    assert_equal %i[verified verified mentioned missing], report.events.map(&:status)
    assert_equal [0, 1], [found["D"].event.chapter.position, found["D"].event.narrative_order],
                 "parmi plusieurs candidats : le premier raconté"
    assert_equal "Mr. Fogg arrive à Suez", found["S"].event.title
    assert_equal "Fix suit Fogg et Passepartout", found["F"].event.title
    assert_nil found["K"].event
    assert_equal [3, 2], [report.found, report.count(:verified)]
  end

  test "contrôles : erreur des résumés absente ou affirmée, agent attendu, ordres du récit et de l'histoire" do
    report = benchmark(reference([
                                   { id: "c1", label: "la version des résumés est corrigée",
                                     forbid: { chapters: [1], all: %w[filature] } },
                                   { id: "c2", label: "affirmé", forbid: { chapters: [1], all: %w[quitt londres] } },
                                   { id: "c3", label: "Fogg part", agent: { event: "D", name: "phileas fogg" } },
                                   { id: "c4", label: "Passepartout n'est que témoin",
                                     agent: { event: "D", name: "passepartout" } },
                                   { id: "c5", label: "départ avant arrivée", story_before: %w[D S] },
                                   { id: "c6", label: "arrivée racontée avant", narrative_before: %w[S D] },
                                   { id: "c7", label: "événement absent", story_before: %w[K D] }
                                 ]))
    assert_equal [true, false, true, false, true, false, false], report.checks.map(&:ok)
    checks = report.checks.index_by(&:id)
    assert_equal ["Fogg et Passepartout quittent Londres"], checks["c2"].events.map(&:title)
    assert_equal "agents : Phileas Fogg", checks["c4"].detail
    assert_equal "rangs dans l'histoire : D = 1, S = 2", checks["c5"].detail
    assert_equal "K n'a pas été retrouvé", checks["c7"].detail
    assert_equal 4, report.failed_checks.size
  end

  test "le jeu du roman pilote se lit et désigne son livre" do
    path = Roman::Narrative::Benchmark::DIR.join("le-tour-du-monde-en-quatre-vingts-jours.yml")
    data = YAML.safe_load_file(path)
    assert_equal 16, data["events"].size
    assert(data["events"].all? { |e| e["id"] && e["chapters"].any? && e["all"].any? })
    refs = data["events"].map { |e| e["id"] }
    data["checks"].each do |check|
      linked = [check.dig("agent", "event"), *check["story_before"], *check["narrative_before"]].compact
      assert (linked - refs).empty?, "#{check['id']} : événements inconnus #{linked - refs}"
    end
    book = Book.new(title: data["book"])
    assert_equal path, Roman::Narrative::Benchmark.path_for(book)
  end

  test "livre sans jeu de référence : erreur explicite" do
    error = assert_raises(ArgumentError) { Roman::Narrative::Benchmark.call(@backbone, path: @path) }
    assert_match(/aucun jeu de référence/, error.message)
  end
end
