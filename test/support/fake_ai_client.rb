# Faux client IA déterministe et GRATUIT pour les tests (aucun appel réseau).
#  - embed : sac de mots haché en 1536 dimensions (des textes proches ont des vecteurs proches) ;
#  - complete_json : extraction KG à partir d'un petit dictionnaire de noms, scores de rerank, résumés,
#    ou contrôle d'équivalence de questions (cache des réponses).
# Il compte les appels et peut simuler des erreurs (fail_on) pour tester la reprise.
class FakeAiClient
  Result = Roman::Ai::RubyLlmClient::Result
  NAMES = { "Phileas Fogg" => "character", "Passepartout" => "character", "Fix" => "character",
            "Londres" => "location", "Suez" => "location", "Reform-Club" => "organization" }.freeze
  ALIASES = { "Phileas Fogg" => ["Fogg", "Mr. Fogg"] }.freeze

  attr_reader :calls

  def initialize(fail_on: ->(_prompt) { false })
    @calls = Hash.new(0)
    @fail_on = fail_on
    @mutex = Mutex.new
  end

  def embed(texts, model:, dimensions:)
    count(:embed)
    { vectors: texts.map { |t| vector(t, dimensions) }, input_tokens: texts.sum { |t| t.length / 4 } }
  end

  def complete_json(model:, system:, prompt:, schema:, max_tokens:)
    raise Faraday::TimeoutError, "simulated timeout" if @fail_on.call(prompt)

    kind = if schema.dig(:properties, :hypotheses) then :what_if
           elsif schema.dig(:properties, :branch_points) then :branch_points
           elsif schema.dig(:properties, :events, :items, :properties, :chapter) then :narrative_macro
           elsif schema.dig(:properties, :events, :items, :properties, :known_key) then :narrative_episode
           elsif schema.dig(:properties, :checks) then :narrative_evidence
           elsif schema.dig(:properties, :used_chapters) then :character_profile
           elsif schema.dig(:properties, :equivalent) then :equivalence
           elsif schema.dig(:properties, :scores) then :rerank
           elsif schema.dig(:properties, :events) then :chapter_summary
           elsif schema.dig(:properties, :itinerary) then :book_summary
           else :extraction
           end
    payload = send(kind, prompt)
    count(kind)
    Result.new(parsed: payload, text: payload.to_json, input_tokens: (system.length + prompt.length) / 4,
               output_tokens: payload.to_json.length / 4, cache_read_tokens: 0, finish_reason: "stop")
  end

  # What If : la première clé d'événement suivant est modifiée, la deuxième n'a plus lieu, les autres sont conservées.
  def what_if(prompt)
    keys = prompt.lines.filter_map { |line| line[/\A([a-z0-9-]+) \|/, 1] }
    effects = keys.each_with_index.map do |key, i|
      { "key" => key, "effect" => %w[modified removed][i] || "kept", "explanation" => "Effet sur #{key}." }
    end
    { "original" => "Dans le roman, tout se passe comme prévu.", "change" => "Le changement proposé a lieu.",
      "consequences" => effects + [{ "key" => "cle-inventee", "effect" => "removed", "explanation" => "inventé" }],
      "hypotheses" => [
        { "title" => "Le voyage continue autrement", "summary" => "Première branche.", "plausibility" => "haute" },
        { "title" => "Tout s'arrête", "summary" => "Deuxième branche.", "plausibility" => "moyenne" },
        { "title" => "Un détour inattendu", "summary" => "Troisième branche.", "plausibility" => "certaine" }
      ] }
  end

  # Embranchements : une question par moment reçu (dernier en premier, pour vérifier le tri), plus une clé inventée,
  # une question hors forme et un doublon, que BranchPass doit écarter.
  def branch_points(prompt)
    keys = prompt.lines.filter_map { |line| line[/\A([a-z0-9-]+) \|/, 1] }
    points = keys.reverse.map { |key| { "key" => key, "question" => "Et si #{key} n'avait pas eu lieu", "interest" => "Tout change." } }
    points += [{ "key" => "cle-inventee", "question" => "Et si rien ?", "interest" => "" },
               { "key" => keys.first.to_s, "question" => "Pourquoi pas ?", "interest" => "" }]
    points << points.first.dup if points.first
    { "branch_points" => points }
  end

  def self.vector(text, dimensions = 1536)
    v = Array.new(dimensions, 0.0)
    Roman::TextNormalizer.normalize(text).split.each { |w| v[Zlib.crc32(w) % dimensions] += 1.0 }
    v[0] += 0.01 # jamais de vecteur nul
    norm = Math.sqrt(v.sum { |x| x * x })
    v.map { |x| x / norm }
  end

  private

  def vector(text, dimensions) = self.class.vector(text, dimensions)

  def count(kind) = @mutex.synchronize { @calls[kind] += 1 }

  def extraction(prompt)
    passage = prompt[/"""\n(.*)\n"""/m, 1].to_s
    present = NAMES.keys.select { |name| passage.include?(name) || ALIASES.fetch(name, []).any? { |a| passage.include?(a) } }
    entities = present.map do |name|
      { "name" => name, "type" => NAMES[name], "aliases" => ALIASES.fetch(name, []),
        "mentions" => [name, *ALIASES.fetch(name, [])].select { |m| passage.include?(m) }, "description" => "#{name} apparaît." }
    end
    { "entities" => entities, "relations" => relations(passage, present) }
  end

  def relations(passage, present)
    sentence = ->(a, b) { passage.split(/(?<=[.!?])\s+/).find { |s| s.include?(a) && s.include?(b) } }
    pairs = [["Passepartout", "accompagne", "Phileas Fogg"], ["Phileas Fogg", "se_rend_a", "Suez"],
             ["Phileas Fogg", "se_rend_a", "Londres"], ["Fix", "poursuit", "Phileas Fogg"], ["Phileas Fogg", "inconnu", "Fix"]]
    pairs.filter_map do |subject, predicate, object|
      next unless present.include?(subject) && present.include?(object)

      quote = sentence.call(subject == "Phileas Fogg" ? "Fogg" : subject, object == "Phileas Fogg" ? "Fogg" : object)
      next unless quote

      { "subject" => subject, "predicate" => predicate, "object" => object, "quote" => quote,
        "assertion_type" => "explicit", "quality_score" => 80, "confidence" => 70 }
    end
  end

  def present(text, type)
    NAMES.select { |name, t| t == type && text.include?(name) }.keys.sort_by { |name| text.index(name) }
  end

  def chapter_summary(prompt)
    text = prompt[/"""\n(.*)\n"""/m, 1].to_s
    places = present(text, "location")
    { "summary" => "Résumé : #{text.squish.truncate(160)}",
      "events" => places.map { |p| { "description" => "Étape à #{p}", "place" => p, "characters" => present(text, "character"), "transport" => "" } },
      "places_in_order" => places, "transports" => [], "time_markers" => [], "characters" => present(text, "character") }
  end

  def book_summary(prompt)
    places = prompt.scan(/Lieux : (.*)$/).flatten.flat_map { |l| l.split(" → ") }.uniq
    { "synopsis" => "Synopsis : Phileas Fogg et Passepartout voyagent de Londres à Suez.",
      "itinerary" => places.map { |p| { "place" => p, "chapters" => [1], "transport_to_next" => "" } },
      "characters" => [{ "name" => "Phileas Fogg", "role" => "héros", "evolution" => "s'ouvre aux autres" }],
      "themes" => ["Le voyage"], "ending" => "Fogg revient à Londres." }
  end

  # Fiche personnage (Roman::Narrative::ProfileWriter) : n'emploie que le nom du personnage et ses relations
  # présentes dans le prompt ; s'appuie sur les deux premiers chapitres cités.
  def character_profile(prompt)
    name = prompt[/^Personnage : (.*)$/, 1]
    partners = prompt.scan(/ — .*? → (.*?)(?: :|$)/).flatten.uniq - [name]
    chapters = prompt.scan(/\[ch\. (\d+)\]/).flatten.map(&:to_i).uniq
    summary = "#{name} voyage tout au long du récit et prend part aux étapes décisives de l'histoire, " \
              "aux côtés de #{partners.first || 'ses compagnons'}, avec constance et sang-froid."
    { "summary" => summary, "role_label" => "Voyageur", "used_chapters" => chapters.first(2) }
  end

  # Narrative Backbone, passe macro : un départ par chapitre, et au dernier chapitre la filature de Fix.
  def narrative_macro(prompt)
    chapters = prompt.scan(/^\[ch\. (\d+)\]/).flatten.map(&:to_i)
    events = chapters.map do |n|
      narrative_event("Phileas Fogg quitte Londres pour Suez", "journey",
                      [["Phileas Fogg", "agent"], ["Passepartout", "witness"]], "Londres")
        .merge("key" => "depart-#{n}", "chapter" => n)
    end
    events << narrative_event("Fix prend Fogg en filature", "decision", [["Fix", "agent"], ["Phileas Fogg", "patient"]], "")
              .merge("key" => "filature", "chapter" => chapters.last)
    { "events" => events }
  end

  # Passe épisodes : reprend le départ du chapitre (clé connue), puis une arrivée à Suez avec un nom inconnu du
  # graphe.
  def narrative_episode(prompt)
    chapter = prompt[/^Chapitre : \[ch\. (\d+)\]/, 1]
    episodes = prompt.scan(/^\[épisode (\d+)\]/).flatten.map(&:to_i)
    { "events" => [
      narrative_event("Fogg et Passepartout quittent Londres", "journey", [["Phileas Fogg", "agent"]], "Londres")
        .merge("known_key" => "depart-#{chapter}", "episode" => episodes.first),
      narrative_event("Mr. Fogg arrive à Suez", "journey", [["Phileas Fogg", "agent"], ["le vieux guide", "witness"]], "Suez")
        .merge("known_key" => "", "episode" => episodes.last)
    ] }
  end

  # Passe de preuves : départ et arrivée confirmés par une citation exacte quand le texte les contient ; la filature
  # de Fix est démentie puis corrigée (« Fix les suivait »), et racontée après coup : elle précède le départ raconté
  # au chapitre précédent (A…).
  def narrative_evidence(prompt)
    passages = prompt.scan(/^\[P (\d+)\] (.*)$/).to_h { |n, text| [n.to_i, text] }
    find = ->(needle) { passages.find { |_, text| text.include?(needle) } }
    checks = prompt.scan(/^- (E\d+) : (.*)$/).map do |key, text|
      before = prompt[/^- (A\d+) : [^\n]*quitte/, 1] if text.start_with?("Fix")
      base = { "key" => key, "corrected_title" => "", "corrected_description" => "", "corrected_agents" => [],
               "retrospective" => before.present?, "retrospective_before" => before.to_s }
      quote, verdict = if text.start_with?("Mr. Fogg arrive à Suez") then ["Mr. Fogg arriva enfin à Suez.", "supported"]
                       elsif text.include?("quitte") then [passages.values.first.to_s[/\A[^.]*\./], "supported"]
                       elsif text.start_with?("Fix") then ["Fix les suivait.", "contradicted"]
                       end
      number, = quote && find.call(quote)
      next base.merge("verdict" => "not_found", "passage" => 0, "quote" => "") unless number

      base.merge("verdict" => verdict, "passage" => number, "quote" => quote).merge(
        if verdict == "contradicted"
          { "corrected_title" => "Fix suit Fogg et Passepartout", "corrected_description" => "Fix les suit.",
            "corrected_agents" => ["Fix"] }
        else
          {}
        end
      )
    end
    { "checks" => checks }
  end

  def narrative_event(title, type, characters, place)
    { "title" => title, "description" => "#{title}.", "type" => type,
      "characters" => characters.map { |name, role| { "name" => name, "role" => role } }, "place" => place,
      "importance" => 4, "time" => "" }
  end

  # Contrôle d'équivalence du cache : équivalentes si elles citent les mêmes noms propres dans le même
  # ordre (premier mot de la question ignoré) ; « Fix soupçonne Fogg » ≠ « Fogg soupçonne Fix ».
  def equivalence(prompt)
    names = lambda do |question|
      question.to_s.split(/\s+/).drop(1).join(" ").scan(/\b[[:upper:]][[:alpha:]-]+/)
    end
    a = names.call(prompt[/Question A : (.*)$/, 1])
    b = names.call(prompt[/Question B : (.*)$/, 1])
    { "equivalent" => a == b, "reason" => a == b ? "mêmes noms, même ordre" : "noms ou rôles différents" }
  end

  def rerank(prompt)
    question = prompt[/Question : (.*)$/, 1].to_s
    words = Roman::TextNormalizer.normalize(question).split.select { |w| w.length > 3 }
    scores = prompt.scan(/^\[(\d+)\] (.*)$/).map do |id, text|
      { "id" => id.to_i, "score" => words.any? { |w| Roman::TextNormalizer.normalize(text).include?(w) } ? 0.9 : 0.1 }
    end
    { "scores" => scores }
  end
end

# Réponse du chatbot sans appel réseau (même contrat que le générateur RubyLLM de Roman::Rag::Answerer) :
# cite le premier passage, transmet le texte en deux morceaux (affichage en flux) et note les consignes reçues.
FAKE_CHAT_RESPONDER = lambda do |instructions:, question:, history:, max_output_tokens:, on_chunk: nil|
  FAKE_CHAT_RESPONDER_CALLS << { instructions: instructions, question: question, history: history.map(&:content),
                                 max_output_tokens: max_output_tokens }
  first_source = instructions[/\[S1\][^\n]*\n(.{0,80})/m, 1]
  text = "D'après [S1] : #{first_source}…"
  on_chunk&.call(text[0, 10])
  on_chunk&.call(text)
  [text, { input: (instructions.length + question.length) / 4, output: 40 }]
end
FAKE_CHAT_RESPONDER_CALLS = []
