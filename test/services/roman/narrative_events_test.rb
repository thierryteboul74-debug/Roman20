require "test_helper"

# Narrative Backbone, WI-1b : registre des événements (docs/NARRATIVE_BACKBONE_PHASE0.md § 3 et § 4.1).
# Aucun appel IA réel : FakeAiClient#narrative_macro / narrative_episode / narrative_evidence.
class Roman::NarrativeEventsTest < ActiveSupport::TestCase
  setup do
    @book = roman_book!
    Roman::Pipeline.process!(book: @book, pdf_path: tiny_pdf_path)
    @graph = @book.active_graph_version
  end

  def build(**) = Roman::Narrative::Builder.call(@graph, layers: %w[profiles events], **)

  def events(backbone) = backbone.narrative_events.includes(:narrative_participants, :narrative_evidences).story_ordered

  def entity(name) = @graph.entities.find_by!(name: name)

  test "couches par défaut : fiches, registre et embranchements du What If (« branches » implique « events »)" do
    assert_equal %w[profiles events branches], Roman::Narrative::Builder.layers
    assert_equal %w[profiles events branches], Roman::Narrative::Builder.layers(%w[branches])
  end

  test "fiches seules : aucun événement, même empreinte qu'en WI-1a" do
    backbone = Roman::Narrative::Builder.call(@graph, layers: %w[profiles])
    assert_empty backbone.narrative_events
    assert_equal Roman::Narrative::Prompt.backbone_sha256(@graph.corpus_version), backbone.prompt_sha256
    assert_equal %w[profiles], backbone.stats["layers"]
    assert_equal 0, @fake_ai.calls[:narrative_macro]
  end

  test "registre : passes macro, épisodes et preuves ; événements prouvés par une citation exacte du texte" do
    backbone = build
    assert_equal %w[finalized active], [backbone.status, backbone.activation_state]
    assert_equal %w[profiles events], backbone.stats["layers"]
    chapters = backbone.corpus_version.chapters.reject(&:preamble?).size
    assert_equal 1, @fake_ai.calls[:narrative_macro]
    assert_equal chapters, @fake_ai.calls[:narrative_episode]
    assert_equal chapters, @fake_ai.calls[:narrative_evidence]

    list = events(backbone).to_a
    assert(list.all? { |e| e.stable_key.match?(/\Ach\d+-[a-z0-9-]+\z/) })
    assert_equal (1..list.size).to_a, list.map(&:narrative_order).sort
    assert_equal (1..list.size).to_a, list.map(&:story_order)

    departure = list.find { |e| e.title == "Fogg et Passepartout quittent Londres" }
    assert_equal "verified", departure.validation_status
    assert_equal %w[episode macro], departure.sources["origins"].sort, "l'épisode a repris la clé structurante"
    assert_equal "Phileas Fogg quitte Londres pour Suez", departure.sources["macro_title"],
                 "la formulation de l'épisode, propre à ce moment du récit, remplace celle de la passe macro"
    assert departure.episode_chunk_id, "ancré sur l'épisode du passage cité"
    assert_equal "macro", departure.episode_chunk.level
    evidence = departure.narrative_evidences.sole
    assert_equal %w[supported micro], [evidence.verdict, evidence.chunk.level]
    assert_equal evidence.quote, evidence.chunk.content[evidence.start_char...evidence.end_char]
    assert_equal evidence.chunk.chapter_id, departure.chapter_id

    roles = departure.narrative_participants.to_h { |p| [p.entity_id, p.role] }
    assert_equal "agent", roles[entity("Phileas Fogg").id]
    assert_equal "witness", roles[entity("Passepartout").id]
    assert_equal "location", roles[entity("Londres").id]
  end

  test "le texte corrige le résumé ; doublon non prouvé d'un chapitre voisin fondu ; noms inconnus du graphe notés" do
    list = events(build).to_a
    corrected = list.find { |e| e.title == "Fix suit Fogg et Passepartout" }
    assert_equal %w[verified corrected], [corrected.validation_status, corrected.sources["verification"]]
    assert_equal "Fix prend Fogg en filature", corrected.sources.dig("correction", "title")
    assert_equal "Fix les suivait.", corrected.narrative_evidences.sole.quote
    agents = corrected.narrative_participants.select { |p| p.role == "agent" }.map(&:entity_id)
    assert_equal [entity("Fix").id], agents
    assert_equal 75, corrected.confidence

    arrival = list.select { |e| e.title == "Mr. Fogg arrive à Suez" }.sole
    assert_equal "verified", arrival.validation_status
    assert_equal [{ "title" => "Mr. Fogg arrive à Suez", "chapter" => arrival.chapter.position + 1 }],
                 arrival.sources["duplicates"], "le doublon non prouvé du chapitre voisin est fondu dans l'événement prouvé"
    assert_includes arrival.sources["unresolved"], "le vieux guide"
    assert_equal "Suez", arrival.sources["place"]
  end

  test "sans citation retrouvée, l'événement reste proposé : jamais canon" do
    @fake_ai.define_singleton_method(:narrative_evidence) do |prompt|
      { "checks" => prompt.scan(/^- (E\d+) : /).flatten.map do |key|
        { "key" => key, "verdict" => "not_found", "passage" => 0, "quote" => "", "retrospective" => false,
          "corrected_title" => "", "corrected_description" => "", "corrected_agents" => [] }
      end }
    end
    list = events(build).to_a
    assert(list.all? { |e| e.validation_status == "proposed" && e.narrative_evidences.empty? && e.confidence == 40 })
    assert_empty NarrativeEvent.canon.where(id: list.map(&:id))
    assert_equal 2, list.count { |e| e.title == "Mr. Fogg arrive à Suez" }, "aucun événement prouvé où les fondre"
  end

  test "analepse attestée par le texte : racontée au dernier chapitre, placée avant le départ qu'elle précède" do
    Roman::Narrative::EvidencePass.retrospective_markers = /Fix les suivait/ # marqueur de retour en arrière du test
    list = events(build).to_a
    flashback = list.find { |e| e.title == "Fix suit Fogg et Passepartout" }
    departure = list.find { |e| e.stable_key == flashback.sources["flashback"] }
    assert_includes departure.title, "quittent Londres"
    assert flashback.narrative_order > departure.narrative_order
    assert_equal departure.story_order - 1, flashback.story_order, "placée juste avant l'événement qu'elle précède"
    assert flashback.flashback?
  ensure
    Roman::Narrative::EvidencePass.retrospective_markers = nil
  end

  test "retour en arrière signalé par le modèle sans marqueur explicite dans le texte : ignoré" do
    list = events(build).to_a
    assert list.none?(&:flashback?)
    assert_equal list.map(&:narrative_order), list.map(&:story_order)
  end

  test "cible d'un retour en arrière désignée sans que le texte raconte le fait après coup : ignorée" do
    original = @fake_ai.method(:narrative_evidence)
    @fake_ai.define_singleton_method(:narrative_evidence) do |prompt|
      original.call(prompt).tap { |r| r["checks"].each { |c| c["retrospective"] = false } }
    end
    list = events(build).to_a
    assert list.none?(&:flashback?)
    assert_equal list.map(&:narrative_order), list.map(&:story_order)
  end

  test "démenti sans correction : rejeté, conservé avec la citation qui le dément, jamais canon" do
    @fake_ai.define_singleton_method(:narrative_evidence) do |prompt|
      checks = prompt.scan(/^- (E\d+) : (.*)$/).map do |key, text|
        quote = prompt[/^\[P 1\] ([^.]*\.)/, 1]
        { "key" => key, "verdict" => text.start_with?("Fix") ? "contradicted" : "supported", "passage" => 1,
          "quote" => if text.start_with?("Mr.") then "Une phrase que le texte ne contient pas du tout."
                     elsif text.start_with?("Fix") then "Fix les suivait."
                     else quote
                     end,
          "corrected_title" => "", "corrected_description" => "", "corrected_agents" => [] }
      end
      { "checks" => checks }
    end
    list = events(build).to_a
    rejected = list.find { |e| e.title == "Fix prend Fogg en filature" }
    assert_equal "rejected", rejected.validation_status
    assert_equal "contradicted", rejected.narrative_evidences.sole.verdict
    refute NarrativeEvent.canon.exists?(rejected.id)

    invented = list.select { |e| e.title == "Mr. Fogg arrive à Suez" }
    assert(invented.all? { |e| e.validation_status == "proposed" && e.narrative_evidences.empty? })
    assert invented.all? { |e| e.sources["verification"] == "quote_not_found" }, "citation introuvable : pas de preuve"
    retries = LlmCall.where(purpose: "narrative_verification").select do |c|
      c.request["prompt"].include?("une première vérification")
    end
    assert_equal 2, retries.size, "une relance par chapitre pour les citations introuvables"
    assert retries.all? { |c| c.request["prompt"].scan(/^- E\d+ : /).size == 1 }, "seuls les événements en cause"
  end

  test "relance : rien n'est refait ni repayé ; une interruption reprend sans repayer les passes faites" do
    failing = true
    @fake_ai.instance_variable_set(:@fail_on, ->(prompt) { failing && prompt.include?("Événements à vérifier") })
    assert_raises(Faraday::TimeoutError) { build }
    backbone = NarrativeBackbone.order(:id).last
    assert_equal "building", backbone.status
    assert_empty backbone.narrative_events
    paid = @fake_ai.calls.slice(:narrative_macro, :narrative_episode)

    failing = false
    assert_equal backbone, build
    assert_equal paid, @fake_ai.calls.slice(:narrative_macro, :narrative_episode), "passes rejouées depuis le cache"
    assert backbone.reload.narrative_events.any?

    calls = @fake_ai.calls.dup
    assert_no_difference %w[NarrativeBackbone.count NarrativeEvent.count LlmCall.count AiSpendEntry.count] do
      assert_equal backbone, build
    end
    assert_equal calls, @fake_ai.calls
  end

  test "ajouter les événements à un backbone de fiches : nouvelle version activée, fiches rejouées gratuitement" do
    first = Roman::Narrative::Builder.call(@graph, layers: %w[profiles])
    profile_calls = @fake_ai.calls[:character_profile]
    second = build
    assert_equal [2, "active", "archived"], [second.version, second.activation_state, first.reload.activation_state]
    assert_equal profile_calls, @fake_ai.calls[:character_profile]
    assert_equal first.character_profiles.count, second.character_profiles.count

    # Un backbone des seules fiches, déjà construit, ne remet pas en service celui sans événements.
    assert_equal first, Roman::Narrative::Builder.call(@graph, layers: %w[profiles])
    assert_equal "active", second.reload.activation_state
  end

  test "backbone finalisé : événements, participants et preuves gelés en base" do
    backbone = build
    event = backbone.narrative_events.first
    assert event.readonly?
    assert_db_rejects(/backbone narratif \d+ est finalized/) do
      NarrativeEvent.where(id: event.id).update_all(title: "Autre")
    end
    assert_db_rejects(/backbone narratif \d+ est finalized/) do
      NarrativeParticipant.where(narrative_backbone_id: backbone.id).delete_all
    end
    assert_db_rejects(/backbone narratif \d+ est finalized/) do
      NarrativeEvidence.where(narrative_backbone_id: backbone.id).delete_all
    end
  end

  test "un événement ne peut pas citer un passage d'un autre corpus ni un chunk qui n'est pas un micro-chunk" do
    backbone = build
    event = backbone.narrative_events.joins(:narrative_evidences).first
    other = sealed_corpus!
    macro = backbone.corpus_version.chunks.macro.first
    open = NarrativeBackbone.start_build!(graph_version: @graph, prompt_sha256: "b" * 64, items_expected: 0)
    copy = event.attributes.except("id", "created_at", "updated_at").merge("narrative_backbone_id" => open.id)
    copy = NarrativeEvent.create!(copy)
    base = { narrative_backbone: open, narrative_event: copy, corpus_version_id: open.corpus_version_id,
             quote: "x", start_char: 0, end_char: 1, verdict: "supported" }
    assert_raises(ActiveRecord::InvalidForeignKey) { NarrativeEvidence.create!(base.merge(chunk_id: macro.id)) }
    assert_raises(ActiveRecord::InvalidForeignKey) do
      NarrativeEvidence.create!(base.merge(chunk_id: other.chunks.micro.first.id))
    end
  end

  test "purge d'un livre : événements, participants et preuves effacés avec le reste" do
    backbone = build
    counts = [backbone.narrative_events.count, backbone.narrative_participants.count,
              backbone.narrative_evidences.count]
    assert counts.all?(&:positive?)
    assert_difference -> { NarrativeEvent.count } => -counts[0], -> { NarrativeParticipant.count } => -counts[1],
                      -> { NarrativeEvidence.count } => -counts[2] do
      Roman::BookPurge.call(@book)
    end
  end

  test "couche inconnue refusée" do
    assert_raises(ArgumentError) { Roman::Narrative::Builder.call(@graph, layers: %w[arcs]) }
  end
end

# Briques sans base ni appel IA : consolidation, clés, citations.
class Roman::NarrativeEventPartsTest < ActiveSupport::TestCase
  Candidate = Roman::Narrative::EventCandidate

  def candidate(ref, title, chapter:, origin:, seq: 0, episode: nil, known_ref: nil, participants: [])
    Candidate.new(ref: ref, title: title, description: title, event_type: "action", chapter: chapter, episode: episode,
                  participants: participants, place: nil, importance: 3, time_label: nil,
                  origins: [origin], summary_ids: [], seq: seq, known_ref: known_ref)
  end

  test "consolidation : une clé structurante n'est reprise qu'une fois ; titres presque identiques fusionnés" do
    sauver = candidate("m-sauver", "Fogg décide de sauver la femme", chapter: 12, origin: "macro", seq: 7,
                                                                     participants: [{ name: "Fogg", role: "agent" }])
    elephant = candidate("m-elephant", "Fogg achète l'éléphant Kiouni", chapter: 11, origin: "macro", seq: 6)
    episodes = {
      12 => [
        candidate("e12-1", "Le cortège traverse la forêt", chapter: 12, origin: "episode", seq: 0, episode: 1),
        candidate("e12-2", "Fogg décide de sauver la jeune femme", chapter: 12, origin: "episode", seq: 1, episode: 2,
                                                                   known_ref: "m-sauver",
                                                                   participants: [{ name: "Aouda", role: "patient" }]),
        candidate("e12-3", "Fogg propose de sauver la femme", chapter: 12, origin: "episode", seq: 2, episode: 2,
                                                              known_ref: "m-sauver"),
        candidate("e12-4", "Le cortège traverse la forêt sacrée", chapter: 12, origin: "episode", seq: 3, episode: 2)
      ],
      11 => [candidate("e11-1", "Fogg achète l'éléphant Kiouni au Parsi", chapter: 11, origin: "episode", episode: 1)]
    }
    merged = Roman::Narrative::EventConsolidator.merge([elephant, sauver], episodes)
    assert_equal %w[m-elephant e12-1 m-sauver e12-3], merged.map(&:ref)
    assert_equal [2, %w[macro episode]], [sauver.episode, sauver.origins]
    assert_equal(%w[Fogg Aouda], sauver.participants.map { |p| p[:name] })
    assert_equal 1, elephant.episode, "titre presque identique sans clé : rattaché à l'événement structurant"
    assert_equal [1, %w[episode]], merged.find { |c| c.ref == "e12-1" }.then { |c| [c.episode, c.origins] },
                 "doublon sans clé dans le chapitre : fusionné, sans déplacer l'ancrage"
  end

  test "citation : coupée, ponctuée ou retouchée par le modèle, seul le texte du livre est retenu" do
    text = "Phileas Fogg avait quitté sa maison de Saville-row à onze\nheures et demie, et il arriva au Reform-Club, " \
           "vaste édifice. Passepartout resta seul."
    batch = [Roman::Narrative::StoryMaterial::Passage.new(chunk_id: 1, episode_chunk_id: 2, start_char: 0,
                                                          content: "Autre passage."),
             Roman::Narrative::StoryMaterial::Passage.new(chunk_id: 3, episode_chunk_id: 2, start_char: 15,
                                                          content: text)]
    pass = Roman::Narrative::EvidencePass.new(nil, nil, nil, ->(_) {})
    found = lambda { |quote, number = 1|
      pass.locate(quote, number, batch)&.then do |passage, m|
        [passage.chunk_id, m.text]
      end
    }

    assert_equal [3, "il arriva au Reform-Club"], found.call("il arriva au Reform-Club.")
    assert_equal [3, "Phileas Fogg avait quitté sa maison de Saville-row à onze\nheures et demie"],
                 found.call("Phileas Fogg avait quitté sa maison de Saville-row à onze heures et demie… Reform-Club")
    assert_equal [3, "Phileas Fogg avait quitté sa maison de Saville-row à"],
                 found.call("Phileas Fogg avait quitté sa maison de Saville-row à midi et quart, et il arriva")
    assert_nil found.call("Fogg discute avec le marin John Bunsby de la nécessité de partir")
    assert_nil found.call("Passepartout")
  end

  test "participants : nom exact ou nom propre ; un lieu est un lieu du graphe, sinon une organisation" do
    graph = building_graph!(sealed_corpus!)
    entity = lambda do |name, type, aliases|
      Entity.create!(graph_version: graph, name: name, entity_type: type).tap do |e|
        aliases.each { |a| EntityAlias.find_or_create_by!(graph_version: graph, entity: e, normalized_alias: a) }
      end
    end
    fogg = entity.call("Phileas Fogg", "character", ["phileas fogg", "fogg"])
    club = entity.call("Reform-Club", "organization", ["reform club"])
    london = entity.call("Londres", "location", ["londres"])
    bank = entity.call("Banque d'Angleterre", "organization", ["londres"]) # même alias qu'un lieu : le lieu l'emporte
    resolver = Roman::Narrative::ParticipantResolver.new(graph)

    assert_equal fogg.id, resolver.resolve("Mr. Fogg")
    assert_equal club.id, resolver.resolve("Reform-Club", location: true), "une institution sert de lieu"
    assert_equal london.id, resolver.resolve("Londres", location: true)
    assert_equal bank.id, resolver.resolve("Londres"), "un acteur n'est jamais un lieu"
    assert_nil resolver.resolve("Phileas Fogg", location: true), "un personnage n'est jamais un lieu"
    assert_nil resolver.resolve("la femme"), "un nom commun n'est jamais rapproché d'un alias"
  end

  test "clés stables : chapitre et mots porteurs, sans accents, uniques" do
    taken = Set.new
    assert_equal "ch12-fogg-decide-sauver-femme",
                 Roman::Narrative::Keys.stable_key(12, "Fogg décide de sauver la femme", taken)
    assert_equal "ch12-fogg-decide-sauver-femme-2",
                 Roman::Narrative::Keys.stable_key(12, "Fogg décide de sauver la femme !", taken)
    assert_equal "ch3-evenement", Roman::Narrative::Keys.stable_key(3, "…", taken)
  end
end
