require "test_helper"

# Transfert d'un livre traité entre bases : export puis import, sans appel IA, triggers actifs.
class Roman::TransferTest < ActiveSupport::TestCase
  setup do
    @source = roman_book!
    Roman::Pipeline.process!(book: @source, pdf_path: tiny_pdf_path)
    @target = roman_book!
    @file = Rails.root.join("tmp/roman_transfer_#{SecureRandom.hex(4)}.roman.json.gz").to_s
  end

  teardown { FileUtils.rm_f(@file) }

  test "un livre exporté puis importé est identique, actif, et ne coûte aucun appel IA" do
    exported = Roman::Transfer::Exporter.call(book: @source, path: @file)
    calls_before = @fake_ai.calls.dup
    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    assert_equal calls_before, @fake_ai.calls, "aucun appel IA pendant l'import"

    source_graph = @source.reload.active_graph_version
    graph = @target.reload.active_graph_version
    assert_equal stats[:graph_version_id], graph.id
    assert_equal %w[finalized active], [graph.status, graph.activation_state]
    assert_equal "sealed", graph.corpus_version.status
    assert stats[:graph_reusable_by_pipeline]
    assert_equal exported[:chunks], graph.corpus_version.chunks.count

    { chunks: ->(g) { g.corpus_version.chunks.order(:level, :position).pluck(:level, :content, :page_start) },
      embeddings: ->(g) { g.corpus_version.chunks.micro.order(:position).pluck(:embedding) },
      summaries: ->(g) { g.corpus_version.corpus_summaries.order(:level, :position).pluck(:level, :content) },
      entities: ->(g) { g.entities.order(:normalized_name).pluck(:name, :entity_type) },
      aliases: ->(g) { g.entity_aliases.order(:normalized_alias).pluck(:normalized_alias, :mention_count) },
      relations: lambda { |g|
        g.relations.joins(:predicate, :subject_entity, :object_entity).order("entities.name", "predicates.code")
         .pluck("entities.name", "predicates.code", :confidence_score)
      },
      evidences: ->(g) { RelationEvidence.where(graph_version: g).order(:quote).pluck(:quote, :start_char) } }
      .each { |name, read| assert_equal read.call(source_graph), read.call(graph), "#{name} identiques" }

    # Les preuves et mentions pointent bien vers les chunks du NOUVEAU corpus (citations exactes).
    assert RelationEvidence.where(graph_version: graph).all? { |e| e.chunk.content[e.start_char...e.end_char] == e.quote }
    assert EntityMention.where(graph_version: graph).all? { |m| m.chunk.corpus_version_id == graph.corpus_version_id }
    assert_empty Roman::Integrity.problems
  end

  test "l'export embarque la fiche : la base d'arrivée peut créer le livre absent puis l'importer" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    sheet = JSON.parse(Zlib::GzipReader.open(@file, &:read)).fetch("book")
    assert_equal @source.title, sheet.dig("attributes", "title")
    assert_equal "Verne", sheet.dig("author", "last_name")

    sheet["attributes"]["title"] = "Absent de cette base #{SecureRandom.hex(4)}"
    book = Roman::Transfer::BookSheet.find_or_create!(sheet)
    Roman::Transfer::Importer.call(path: @file, book: book)
    assert_equal "finalized", book.reload.active_graph_version.status
  end

  test "après import, relancer le pipeline sur le même PDF ne refait (et ne repaie) rien" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    Roman::Transfer::Importer.call(path: @file, book: @target)
    calls_before = @fake_ai.calls.dup
    result = Roman::Pipeline.process!(book: @target, pdf_path: tiny_pdf_path)
    assert_equal :ready, result.status
    assert_equal @target.active_graph_version, result.graph_version
    assert_equal calls_before, @fake_ai.calls
  end

  test "un second import du même PDF est refusé, sans rien écrire" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    Roman::Transfer::Importer.call(path: @file, book: @target)
    counts = [CorpusVersion.count, GraphVersion.count, LlmCall.count]
    error = assert_raises(Roman::Transfer::Error) { Roman::Transfer::Importer.call(path: @file, book: @target) }
    assert_match(/déjà importé/, error.message)
    assert_equal counts, [CorpusVersion.count, GraphVersion.count, LlmCall.count]
  end

  test "le même PDF sans graphe abouti (traitement interrompu) ne bloque pas l'import" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    sha = @source.corpus_versions.first.source_sha256
    stuck = building_graph!(sealed_corpus!(@target, sha: sha))

    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    graph = @target.reload.active_graph_version
    assert_equal stats[:graph_version_id], graph.id
    assert_equal "finalized", graph.status
    assert_equal "building", stuck.reload.status, "l'ancien graphe n'est pas modifié"
    assert_empty Roman::Integrity.problems
  end

  test "le livre cible a déjà un graphe actif : il le garde, le graphe importé reste candidat" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    other_pdf = TinyPdf.write(Rails.root.join("tmp/roman_test_#{SecureRandom.hex(4)}.pdf").to_s,
                              [["I", "UN AUTRE ROMAN", "", *RomanAiTestHelper::PAGE]])
    Roman::Pipeline.process!(book: @target, pdf_path: other_pdf)
    previous = @target.reload.active_graph_version
    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    assert_equal "finalized/candidate", stats[:graph]
    assert_equal previous, @target.reload.active_graph_version
  ensure
    FileUtils.rm_f(other_pdf) if other_pdf
  end

  # ---------- Format 2 : Narrative Backbone, mise à jour ----------
  def build_backbone!(book) = Roman::Narrative::Builder.call(book.reload.active_graph_version, layers: %w[profiles])
  def profiles_of(book) = book.reload.active_narrative_backbone.character_profiles.joins(:entity)
                              .order("entities.name").pluck("entities.name", :role_label, :summary)
  def rewrite_export!(path = @file)
    data = JSON.parse(Zlib::GzipReader.open(path, &:read))
    yield data
    Zlib::GzipWriter.open(path) { |gz| gz.write(JSON.generate(data)) }
  end

  test "format 2 : le backbone actif et ses fiches voyagent avec le livre, et sont en service à l'arrivée" do
    build_backbone!(@source)
    exported = Roman::Transfer::Exporter.call(book: @source, path: @file)
    assert_equal [1, 2], exported.values_at(:narrative_backbones, :character_profiles)

    calls_before = @fake_ai.calls.dup
    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    assert_equal calls_before, @fake_ai.calls
    assert_equal ["import complet", 2], stats.values_at(:mode, :character_profiles)
    backbone = @target.reload.active_narrative_backbone
    assert_equal %w[finalized active], [backbone.status, backbone.activation_state]
    assert_equal @target.active_graph_version, backbone.graph_version
    assert_equal "succeeded", backbone.pipeline_run.status
    assert_equal profiles_of(@source), profiles_of(@target)
    assert backbone.character_profiles.all? { |p| p.entity.graph_version_id == backbone.graph_version_id }
    assert_empty Roman::Integrity.problems
  end

  test "mise à jour : un livre importé avant ses fiches les reçoit au second import, sans doublon" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    Roman::Transfer::Importer.call(path: @file, book: @target)
    assert_nil @target.reload.active_narrative_backbone
    graph = @target.active_graph_version

    build_backbone!(@source)
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    counts = -> { [Book.count, CorpusVersion.count, GraphVersion.count, Entity.count, CorpusSummary.count] }
    before = counts.call
    # Source et cible partagent ici la même base et le même PDF : livre d'arrivée imposé.
    stats = Roman::Transfer::Receiver.call(path: @file, book_id: @target.id)
    assert_equal before, counts.call, "ni livre, ni corpus, ni graphe, ni résumé en double"
    assert_equal ["mise à jour", @target.id, { summaries: 0, character_profiles: 2, narrative_events: 0 }],
                 stats.values_at(:mode, :book_id, :added)
    assert_equal graph, @target.reload.active_narrative_backbone.graph_version
    assert_equal profiles_of(@source), profiles_of(@target)
    assert_empty Roman::Integrity.problems

    error = assert_raises(Roman::Transfer::UpToDate) { Roman::Transfer::Receiver.call(path: @file, book_id: @target.id) }
    assert_match(/déjà à jour/, error.message)
  end

  test "même PDF, autre traitement mais pas plus récent : refus explicite, sans rien écrire" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    Roman::Transfer::Importer.call(path: @file, book: @target)
    rewrite_export! { |data| data["tables"]["graph_versions"].first["prompt_sha256"] = "f" * 64 }
    counts = [CorpusVersion.count, GraphVersion.count, LlmCall.count, PipelineRun.count]
    error = assert_raises(Roman::Transfer::Error) { Roman::Transfer::Importer.call(path: @file, book: @target) }
    assert_not_kind_of Roman::Transfer::UpToDate, error
    assert_match(/déjà dans cette base une version aussi récente/, error.message)
    assert_equal counts, [CorpusVersion.count, GraphVersion.count, LlmCall.count, PipelineRun.count]
  end

  test "même PDF retraité depuis : la version plus récente est importée et mise en service, l'ancienne archivée" do
    build_backbone!(@source)
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    Roman::Transfer::Importer.call(path: @file, book: @target)
    previous = @target.reload.active_graph_version
    previous_backbone = @target.active_narrative_backbone
    rewrite_export! do |data| # autre traitement (autre prompt d'extraction), finalisé plus tard
      data["tables"]["graph_versions"].first["prompt_sha256"] = "f" * 64
      data["tables"]["graph_versions"].first["finalized_at"] = 1.hour.from_now.iso8601(6)
    end

    stats = assert_difference -> { CorpusVersion.count } => 1, -> { GraphVersion.count } => 1 do
      Roman::Transfer::Importer.call(path: @file, book: @target)
    end
    assert_equal "remplacement", stats[:mode]
    graph = @target.reload.active_graph_version
    assert_equal stats[:graph_version_id], graph.id
    assert_equal "archived", previous.reload.activation_state
    assert_equal graph, @target.active_narrative_backbone.graph_version
    assert_equal "archived", previous_backbone.reload.activation_state
    assert_empty Roman::Integrity.problems
  end

  test "un export au format 1 (sans backbone narratif) reste importable" do
    build_backbone!(@source)
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    rewrite_export! do |data|
      data["format_version"] = 1
      data["tables"].delete("narrative_backbones")
      data["tables"].delete("character_profiles")
    end
    stats = Roman::Transfer::Importer.call(path: @file, book: @target)
    assert_equal ["import complet", 0], stats.values_at(:mode, :character_profiles)
    assert_equal "finalized", @target.reload.active_graph_version.status
  end

  # ---------- Format 3 : registre des événements (WI-1b) ----------
def build_events!(book) = Roman::Narrative::Builder.call(book.reload.active_graph_version, layers: %w[profiles events])
def build_branches!(book) = Roman::Narrative::Builder.call(book.reload.active_graph_version, layers: %w[branches])
def branches_of(book)
  book.reload.active_narrative_backbone.narrative_branch_points.order(:rank)
      .map { |p| [p.rank, p.question, p.interest, p.narrative_event.stable_key, p.llm_call&.purpose] }
end

# Ce qui ne dépend pas des identifiants locaux : clé, contenu, ordres, chapitre, participants, preuves.
def events_of(book)
  book.reload.active_narrative_backbone.narrative_events.narrative_ordered.map do |event|
    [event.stable_key, event.title, event.validation_status, event.narrative_order, event.story_order,
     event.chapter.position, event.episode_chunk&.position, event.sources.except("summary_ids"),
     event.narrative_participants.joins(:entity).order("entities.name").pluck("entities.name", :role),
     event.narrative_evidences.map { |e| [e.quote, e.start_char, e.verdict, e.chunk.level, e.chunk.position] }]
  end
end

test "format 3 : le registre des événements voyage avec le backbone, preuves et participants renumérotés" do
  build_events!(@source)
  exported = Roman::Transfer::Exporter.call(book: @source, path: @file)
  assert exported[:narrative_events].positive?
  assert exported[:narrative_evidences].positive?
  assert_equal Roman::Transfer::FORMAT_VERSION, Roman::Transfer.read(@file)["format_version"]

  calls_before = @fake_ai.calls.dup
  stats = Roman::Transfer::Importer.call(path: @file, book: @target)
  assert_equal calls_before, @fake_ai.calls, "aucun appel IA pendant l'import"
  assert_equal exported[:narrative_events], stats[:narrative_events]
  assert_equal events_of(@source), events_of(@target)

  backbone = @target.reload.active_narrative_backbone
  assert_equal @source.active_narrative_backbone.prompt_sha256, backbone.prompt_sha256
  corpus = backbone.corpus_version
  assert backbone.narrative_evidences.all? { |e| e.chunk.corpus_version_id == corpus.id }
  assert backbone.narrative_evidences.all? { |e| e.chunk.content[e.start_char...e.end_char] == e.quote }
  assert backbone.narrative_participants.all? { |p| p.entity.graph_version_id == backbone.graph_version_id }
  summary_ids = backbone.narrative_events.flat_map { |e| Array(e.sources["summary_ids"]) }
  assert summary_ids.any?
  assert_equal summary_ids.uniq.sort, corpus.corpus_summaries.where(id: summary_ids).pluck(:id).sort
  assert_empty Roman::Integrity.problems
end

test "format 4 : les embranchements du What If voyagent avec le backbone, rattachés aux événements importés" do
  build_branches!(@source)
  exported = Roman::Transfer::Exporter.call(book: @source, path: @file)
  assert exported[:narrative_branch_points].positive?
  Roman::Transfer::Importer.call(path: @file, book: @target)
  assert_equal branches_of(@source), branches_of(@target)
  backbone = @target.reload.active_narrative_backbone
  assert(backbone.narrative_branch_points.all? { |p| p.narrative_event.narrative_backbone_id == backbone.id })
  assert_empty Roman::Integrity.problems
end

test "format 3, mise à jour : un livre importé avec ses seules fiches reçoit le registre des événements" do
  build_backbone!(@source)
  Roman::Transfer::Exporter.call(book: @source, path: @file)
  Roman::Transfer::Importer.call(path: @file, book: @target)
  profiles_only = @target.reload.active_narrative_backbone

  build_events!(@source)
  Roman::Transfer::Exporter.call(book: @source, path: @file)
  stats = Roman::Transfer::Receiver.call(path: @file, book_id: @target.id)
  assert_equal "mise à jour", stats[:mode]
  assert_equal 0, stats[:added][:summaries]
  assert stats[:added][:narrative_events].positive?
  assert_equal events_of(@source), events_of(@target)
  assert_equal "archived", profiles_only.reload.activation_state
  summary_ids = @target.active_narrative_backbone.narrative_events.flat_map { |e| Array(e.sources["summary_ids"]) }
  assert_equal summary_ids.uniq.sort, CorpusSummary.where(id: summary_ids, corpus_version_id:
                                                            profiles_only.corpus_version_id).pluck(:id).sort
  assert_empty Roman::Integrity.problems

  error = assert_raises(Roman::Transfer::UpToDate) { Roman::Transfer::Receiver.call(path: @file, book_id: @target.id) }
  assert_match(/même backbone narratif/, error.message)
end

test "un export au format 2 (backbone sans événements) reste importable" do
  build_events!(@source)
  Roman::Transfer::Exporter.call(book: @source, path: @file)
  rewrite_export! do |data|
    data["format_version"] = 2
    %w[narrative_events narrative_participants narrative_evidences].each { |name| data["tables"].delete(name) }
  end
  stats = Roman::Transfer::Importer.call(path: @file, book: @target)
  assert_equal 0, stats[:narrative_events]
  assert_equal 2, stats[:character_profiles]
end

test "un fichier qui n'est pas un export est refusé proprement" do
    File.write(@file, "pas un export")
    error = assert_raises(Roman::Transfer::Error) { Roman::Transfer::Receiver.call(path: @file) }
    assert_match(/fichier illisible/, error.message)
  end

  test "l'export ne garde que les résumés en service" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    corpus = @source.reload.active_graph_version.corpus_version
    served = [Roman::Rag::Retriever.chapter_summaries(corpus), Roman::Rag::Retriever.macro_summaries(corpus)]
             .map { |scope| scope.pick(:prompt_sha256) }.compact
    exported = Roman::Transfer.read(@file).dig("tables", "corpus_summaries")
    assert exported.any?
    assert_equal served.sort, exported.map { |row| row["prompt_sha256"] }.uniq.sort
  end

  test "un prédicat absent de la base cible bloque l'import avant toute écriture" do
    Roman::Transfer::Exporter.call(book: @source, path: @file)
    data = JSON.parse(Zlib::GzipReader.open(@file, &:read))
    data["predicates"] << { "code" => "inconnu" }
    Zlib::GzipWriter.open(@file) { |gz| gz.write(JSON.generate(data)) }
    assert_no_difference -> { CorpusVersion.count } do
      error = assert_raises(Roman::Transfer::Error) { Roman::Transfer::Importer.call(path: @file, book: @target) }
      assert_match(/prédicats absents : inconnu/, error.message)
    end
  end
end
