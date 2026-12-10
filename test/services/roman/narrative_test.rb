require "test_helper"

# Narrative Backbone, WI-1a : fiches personnages (docs/NARRATIVE_BACKBONE_PHASE0.md). Aucun appel IA réel.
class Roman::NarrativeTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
  end

  # Fiches personnages (WI-1a) : les autres couches ont leurs propres tests.
  def build(**options) = Roman::Narrative::Builder.call(@graph, **{ layers: %w[profiles] }.merge(options))

  # Fix est cité mais le jeu de test ne dit rien de lui (ni extrait de résumé ni relation) : pas de fiche.
  def characters = %w[Passepartout Phileas\ Fogg]

  test "le pipeline programme le backbone narratif après l'activation du graphe" do
    book = roman_book!
    assert_enqueued_with(job: Roman::BuildBackboneJob) do
      Roman::Pipeline.process!(book: book, pdf_path: tiny_pdf_path)
    end
    assert_equal book.active_graph_version.id, enqueued_jobs.last["arguments"].first
  end

  test "fiches personnages : un appel par personnage, run narrative_build, backbone finalisé et actif" do
    backbone = build
    assert_equal %w[finalized active], [backbone.status, backbone.activation_state]
    assert_equal 1, backbone.version
    run = backbone.pipeline_run
    assert_equal %w[narrative_build succeeded], [run.kind, run.status]
    assert_equal 3, run.chunks_expected, "Fix, Passepartout et Phileas Fogg : personnages candidats"

    profiles = backbone.character_profiles.includes(:entity, :llm_call).to_a
    assert_equal characters, profiles.map { |p| p.entity.name }.sort
    chapters = @graph.corpus_version.chapters.pluck(:position)
    profiles.each do |profile|
      assert profile.summary.start_with?(profile.entity.name)
      assert_equal "Voyageur", profile.role_label
      assert_equal "character_profile", profile.llm_call.purpose
      assert_includes chapters, profile.spoiler_chapter
      assert profile.sources["relation_ids"].is_a?(Array)
    end
    assert_equal({ "total" => 2, "skipped" => 1, "rejected" => 0 }, backbone.stats["profiles"])
    assert_equal backbone, @book.reload.active_narrative_backbone
    assert_equal 2, AiSpendEntry.where(llm_call_id: profiles.map(&:llm_call_id), purpose: "character_profile").count
  end

  test "la matière d'une fiche ne vient que du pipeline : rôle du synopsis, relations, extraits des résumés" do
    fogg = @graph.entities.find_by!(name: "Phileas Fogg")
    presence = Roman::Narrative::ProfileWriter.candidates(@graph).to_h { |e, p| [e.id, p] }.fetch(fogg.id)
    context = Roman::Narrative::CharacterContext.new(@graph).for(fogg, presence)
    assert_match "Personnage : Phileas Fogg", context.prompt
    assert_match "Rôle donné par le synopsis du livre : héros", context.prompt
    assert_match "Passepartout — accompagne → Phileas Fogg", context.prompt
    assert_match(/\[ch\. \d+\] Résumé :/, context.prompt)
    assert_no_match(/s'ouvre aux autres/, context.prompt, "l'évolution du synopsis raconte la fin : jamais transmise")
    assert context.chapters.any?
  end

  test "relance : rien n'est refait ni repayé" do
    backbone = build
    calls = @fake_ai.calls.dup
    assert_no_difference %w[NarrativeBackbone.count CharacterProfile.count LlmCall.count AiSpendEntry.count PipelineRun.count] do
      assert_equal backbone, build
    end
    assert_equal calls, @fake_ai.calls
  end

  test "backbone finalisé : gelé en base comme un graphe finalisé" do
    backbone = build
    profile = backbone.character_profiles.first
    assert profile.readonly?
    assert_db_rejects(/backbone narratif \d+ est finalized/) { CharacterProfile.where(id: profile.id).update_all(summary: "x" * 90) }
    assert_db_rejects(/backbone narratif \d+ est finalized/) { CharacterProfile.where(id: profile.id).delete_all }
    assert_db_rejects(/seules l'activation/) { NarrativeBackbone.where(id: backbone.id).update_all(stats: {}) }
    assert_db_rejects(/suppression du backbone narratif/) { NarrativeBackbone.where(id: backbone.id).delete_all }
  end

  test "un backbone ne peut naître que d'un graphe finalisé" do
    graph = building_graph!(sealed_corpus!(roman_book!))
    assert_raises(ArgumentError) { Roman::Narrative::Builder.call(graph) }
    assert_db_rejects(/graphe finalisé/) do
      NarrativeBackbone.start_build!(graph_version: graph, prompt_sha256: "a" * 64, items_expected: 0)
    end
  end

  test "nom absent des sources : une relance avec les noms en cause, puis rejet (le portrait sans IA reste)" do
    @fake_ai.define_singleton_method(:character_profile) do |prompt|
      name = prompt[/^Personnage : (.*)$/, 1]
      { "summary" => "#{name} croise Napoléon lors de son voyage et partage avec lui des souvenirs d'enfance tenaces.",
        "role_label" => "Voyageur", "used_chapters" => [] }
    end
    backbone = build
    assert_empty backbone.character_profiles
    assert_equal({ "total" => 0, "skipped" => 1, "rejected" => 2 }, backbone.stats["profiles"])
    assert_equal 4, @fake_ai.calls[:character_profile], "une relance par personnage"
    retry_call = LlmCall.where(pipeline_run: backbone.pipeline_run).order(:id).last
    assert_match "noms absents des éléments ci-dessus (Napoléon)", retry_call.request["prompt"]
  end

  test "le début de phrase ou de citation n'est pas pris pour un nom propre" do
    writer = Roman::Narrative::ProfileWriter.new(build, Roman::Ai::Gateway.new, ->(_) {})
    names = writer.send(:unknown_names, "Impulsif, il suit Fogg. « Quelquefois », dit-il à Londres et à Paris.",
                        "Personnage : Fogg\n- [ch. 1] Il quitte Londres.")
    assert_equal ["Paris"], names
  end

  test "un lieu, une organisation ou un objet du graphe n'est pas un nom inventé ; un personnage absent, si" do
    backbone = build
    world = @graph.entities.where.not(entity_type: "character").first!
    other = @graph.entities.where(entity_type: "character").first!
    word = world.name[/\p{Lu}\p{L}+/]
    writer = Roman::Narrative::ProfileWriter.new(backbone, Roman::Ai::Gateway.new, ->(_) {})
    assert_empty writer.send(:unknown_names, "Il traverse #{world.name} sans hâte.", "Personnage : X")
    assert word, "le graphe de test a un lieu nommé"
    assert_equal other.name.scan(/\p{Lu}\p{L}+/),
                 writer.send(:unknown_names, "Il croise #{other.name} sans hâte.", "Personnage : X")
  end

  test "le contrôle des noms fait partie de l'empreinte du backbone" do
    before = Roman::Narrative::Prompt.profile_sha256
    Roman::Narrative::ProfileWriter.send(:remove_const, :NAME_CHECK_VERSION)
    Roman::Narrative::ProfileWriter.const_set(:NAME_CHECK_VERSION, "names/test")
    refute_equal before, Roman::Narrative::Prompt.profile_sha256
  ensure
    Roman::Narrative::ProfileWriter.send(:remove_const, :NAME_CHECK_VERSION)
    Roman::Narrative::ProfileWriter.const_set(:NAME_CHECK_VERSION, "names/2")
  end

  test "marque-page : la fiche n'est lisible que si elle ne dévoile rien au-delà du chapitre atteint" do
    build
    profile = CharacterProfile.active_for(@graph, @graph.entities.find_by!(name: "Passepartout").id)
    assert profile.readable_until?(nil)
    assert profile.readable_until?(profile.spoiler_chapter)
    refute profile.readable_until?(profile.spoiler_chapter - 1)
  end

  test "nouvelle empreinte (réglages, prompt ou résumés changés) : nouvelle version, activée, l'ancienne archivée" do
    first = build
    settings = RomanAi.config.narrative.profiles
    original = settings.min_mentions
    settings.min_mentions = original + 1
    second = build
    assert_equal 2, second.version
    assert_equal %w[archived active], [first.reload.activation_state, second.activation_state]
  ensure
    settings.min_mentions = original if settings
  end

  test "purge d'un livre : backbone et fiches effacés avec le reste" do
    build
    assert_difference -> { NarrativeBackbone.count } => -1, -> { CharacterProfile.count } => -2 do
      Roman::BookPurge.call(@book)
    end
  end
end
