# WI-1b, passe de preuves : chaque événement candidat est confronté au TEXTE de son chapitre (micro-chunks
# numérotés) ; le modèle rend un verdict et une citation, que Ruby retrouve dans le passage (Roman::QuoteLocator).
# Une citation introuvable invalide la preuve (docs/NARRATIVE_BACKBONE_PHASE0.md § 3.2).
#  - supported       : le texte montre l'événement tel qu'il est décrit ;
#  - contradicted    : le texte montre autre chose ; avec une correction (titre, description, agents), c'est la
#                      version corrigée qui sera enregistrée, appuyée par la citation ;
#  - not_found       : le chapitre n'en parle pas (ou le modèle ne l'a pas vérifié) ;
#  - quote_not_found : verdict rendu, mais citation absente du texte : aucune preuve.
# Retour en arrière : seul le texte peut l'attester. Le modèle reçoit aussi les derniers événements du chapitre
# précédent (A1…) ; quand le texte raconte un fait après coup (retrospective), il désigne l'événement raconté avant
# qui se produit pourtant après (before_ref). Retenu seulement si le passage cité, ou celui qui le précède, porte
# un marqueur explicite de retour en arrière (RETROSPECTIVE_MARKERS) : un modèle léger en signale à tort.
# Un appel par chapitre (par lots de passages pour un chapitre très long), en parallèle ; une relance pour les
# événements dont la citation est introuvable.
module Roman
  module Narrative
    class EvidencePass
      Check = Struct.new(:verdict, :passage, :match, :correction, :llm_call, :quote, :retrospective, :before_ref,
                         keyword_init: true)
      PREVIOUS_EVENTS = 8 # derniers événements du chapitre précédent transmis (cibles d'un retour en arrière)
      RETROSPECTIVE_MARKERS = Regexp.new(
        [
          "on se (?:le )?rappel(?:le|ait)", "on se souvient", "on n['’]a pas oublié", "la veille", "l['’]avant-veille",
          "quelques (?:heures|jours|instants|minutes) (?:plus tôt|auparavant)", "il faut dire (?:ici )?que", "revenons",
          "it (?:will|must) be remembered", "the day before", "earlier that (?:day|morning|evening|night)"
        ].map { |phrase| "(?<!\\p{L})#{phrase.gsub(' ', '\\s+')}(?!\\p{L})" }.join("|"), Regexp::IGNORECASE
      )
      RANK = { "supported" => 3, "contradicted" => 2, "quote_not_found" => 1, "not_found" => 0 }.freeze
      MIN_QUOTE = 12 # caractères…
      MIN_QUOTE_WORDS = 3 # … et mots : un nom seul ne prouve rien
      MIN_FRAGMENT = 25
      MIN_WORDS = 8     # suite de mots exacte minimale quand le modèle a changé un mot de la citation…
      MIN_SHARE = 0.6   # … et part de la citation qu'elle doit couvrir
      ELLIPSIS = /\s*(?:\[…\]|\(…\)|\[\.\.\.\]|…|\.\.\.)\s*/
      EDGES = /\A[\s«»"“”.…,;:–—-]+|[\s«»"“”.…,;:!?–—-]+\z/

      class << self
        attr_writer :retrospective_markers # tests : autre marqueur (le mini-livre de test n'en contient pas)

        def retrospective_markers = @retrospective_markers || RETROSPECTIVE_MARKERS
      end

      def self.call(backbone, material, candidates, gateway:, log:)
        new(backbone, material, gateway, log).call(candidates)
      end

      def initialize(backbone, material, gateway, log)
        @backbone = backbone
        @material = material
        @gateway = gateway
        @log = log
        @settings = RomanAi.config.narrative
      end

      # Retourne { ref du candidat => Check } (le meilleur verdict obtenu sur les lots du chapitre).
      def call(candidates)
        by_chapter = candidates.group_by(&:chapter)
        positions = by_chapter.keys.sort
        jobs = positions.each_with_index.flat_map do |position, i|
          chapter = @material.chapter_at(position)
          previous = i.positive? ? by_chapter[positions[i - 1]].last(PREVIOUS_EVENTS) : []
          batches = batches(@material.passages(chapter))
          batches.each_with_index.map do |batch, index|
            [chapter, by_chapter[position], previous, batch, index, batches.size]
          end
        end
        results = Roman::Parallel.map(jobs, concurrency: @settings.concurrency) { |job| verify(*job) }
        checks = results.each_with_object({}) do |found, best|
          found.each { |ref, check| best[ref] = check if better?(check, best[ref]) }
        end
        tally = candidates.map { |c| checks[c.ref]&.verdict || "not_found" }.tally
        @log.call("Passe de preuves : #{tally.sort.map { |verdict, n| "#{n} #{verdict}" }.join(', ')}")
        checks
      end

      def batches(passages)
        budget = @settings.events.evidence.max_passage_chars
        passages.each_with_object([[]]) do |passage, groups|
          groups << [] if groups.last.any? && groups.last.sum { |p| p.content.length } + passage.content.length > budget
          groups.last << passage
        end.reject(&:empty?)
      end

      # La citation dans le passage indiqué, sinon dans les autres passages du lot. À défaut de la citation entière :
      # sans sa ponctuation de début et de fin, puis son plus long fragment (citation coupée par « … »), puis la plus
      # longue suite de mots exacte à son début ou à sa fin (mot changé par le modèle). Le texte enregistré est
      # toujours celui du livre. Retourne [passage, QuoteLocator::Match] ou nil.
      def locate(quote, number, batch)
        return if quote.length < MIN_QUOTE || quote.split.size < MIN_QUOTE_WORDS

        indicated = batch[number - 1] if number.between?(1, batch.size)
        passages = ([indicated] + batch).compact.uniq
        variants(quote).each do |variant|
          passages.each do |passage|
            match = QuoteLocator.new(passage.content).locate(variant, min_length: MIN_QUOTE)
            return [passage, match] if match
          end
        end
        partial(quote, passages)
      end

      private

      def better?(check, current) = current.nil? || RANK[check.verdict] > RANK[current.verdict]

      def verify(chapter, list, previous, batch, index, count)
        keys = list.each_with_index.to_h { |candidate, i| ["E#{i + 1}", candidate] }
        context = previous.each_with_index.to_h { |candidate, i| ["A#{i + 1}", candidate] }
        parsed, call = generate(chapter, prompt(chapter, keys, context, batch, index, count), "b#{index}")
        checks = read(parsed, keys, context, batch, call)
        missing = keys.select { |_, candidate| checks[candidate.ref]&.verdict == "quote_not_found" }
        return checks if missing.empty?

        prompt = prompt(chapter, missing, context, batch, index, count) + EventPrompt::EVIDENCE_RETRY
        parsed, call = generate(chapter, prompt, "b#{index}r")
        read(parsed, missing, context, batch, call).each do |ref, check|
          checks[ref] = check if better?(check, checks[ref])
        end
        checks
      end

      def read(parsed, keys, context, batch, call)
        targets = context.merge(keys)
        Array(parsed["checks"]).each_with_object({}) do |item, checks|
          candidate = keys[item["key"].to_s.strip]
          next unless candidate

          check = check(item, batch, call)
          target = targets[item["retrospective_before"].to_s.strip]
          check.before_ref = target.ref if check.retrospective && target && target != candidate && marked?(check, batch)
          checks[candidate.ref] = check if better?(check, checks[candidate.ref])
        end
      end

      def check(item, batch, call)
        verdict = item["verdict"]
        return Check.new(verdict: "not_found") unless %w[supported contradicted].include?(verdict)

        quote = item["quote"].to_s.strip
        passage, match = locate(quote, item["passage"].to_i, batch)
        return Check.new(verdict: "quote_not_found", quote: quote) unless match

        Check.new(verdict: verdict, passage: passage, match: match, llm_call: call,
                  retrospective: item["retrospective"] == true,
                  correction: (correction(item) if verdict == "contradicted"))
      end

      # Le passage cité, ou celui qui le précède (le retour en arrière peut commencer un peu plus haut), annonce-t-il
      # explicitement un retour en arrière ?
      def marked?(check, batch)
        index = batch.index(check.passage)
        [batch[index], (batch[index - 1] if index.positive?)].compact.any? do |passage|
          passage.content.match?(self.class.retrospective_markers)
        end
      end

      def correction(item)
        title = item["corrected_title"].to_s.squish.sub(/[\s.;:]+\z/, "")
        return if title.empty?

        { title: title, description: item["corrected_description"].to_s.squish.presence || title,
          agents: Array(item["corrected_agents"]).map { |name| name.to_s.squish }.compact_blank.uniq }
      end

      def variants(quote)
        fragments = quote.split(ELLIPSIS).map { |f| f.gsub(EDGES, "") }.select { |f| f.length >= MIN_FRAGMENT }
        [quote, quote.gsub(EDGES, ""), *fragments.sort_by { |f| -f.length }].uniq
      end

      def partial(quote, passages)
        words = quote.split(ELLIPSIS).max_by(&:length).to_s.gsub(EDGES, "").split
        needed = [MIN_WORDS, (words.size * MIN_SHARE).ceil].max
        return if words.size < needed

        best = nil
        passages.each do |passage|
          locator = QuoteLocator.new(passage.content)
          %i[first last].each do |side|
            size = longest(words, side) { |text| locator.locate(text, min_length: MIN_QUOTE) }
            next if size < needed || (best && best[:size] >= size)

            best = { passage: passage, size: size,
                     match: locator.locate(words.public_send(side, size).join(" "), min_length: MIN_QUOTE) }
          end
        end
        best && [best[:passage], best[:match]]
      end

      # Plus grand nombre de mots retrouvés au début (:first) ou à la fin (:last) de la citation. Recherche
      # dichotomique : si k mots sont retrouvés, k - 1 le sont aussi.
      def longest(words, side)
        low = 0
        high = words.size
        while low < high
          mid = (low + high + 1) / 2
          yield(words.public_send(side, mid).join(" ")) ? low = mid : high = mid - 1
        end
        low
      end

      def prompt(chapter, keys, context, batch, index, count)
        events = keys.map do |key, c|
          actors = c.participants.map { |p| p[:name] }
          "- #{key} : #{c.title}. #{c.description}#{" (acteurs : #{actors.join(', ')})" if actors.any?}"
        end
        told = context.map { |key, c| "- #{key} : #{c.title}#{" (#{c.time_label})" if c.time_label}" }
        part = count > 1 ? " (partie #{index + 1} sur #{count} du chapitre)" : ""
        [
          "Livre : #{@material.book_label}",
          "Chapitre : [ch. #{chapter.position}] #{chapter.title}",
          (if told.any?
             "\nRacontés juste avant ce chapitre (à ne pas vérifier ; cibles possibles d'un retour en arrière) :\n" \
               "#{told.join("\n")}"
           end),
          "\nÉvénements à vérifier :\n#{events.join("\n")}",
          "\nPassages du chapitre#{part}, dans l'ordre du texte :",
          batch.each_with_index.map { |passage, i| "[P #{i + 1}] #{passage.content.squish}" }.join("\n\n")
        ].compact.join("\n")
      end

      def generate(chapter, prompt, label)
        sha = EventPrompt.sha256
        @gateway.complete_json_for_pipeline(
          run: @backbone.pipeline_run, purpose: "narrative_verification", model: @settings.model,
          system: EventPrompt::EVIDENCE_SYSTEM, prompt: prompt, schema: EventPrompt.evidence_schema,
          max_tokens: @settings.events.evidence.max_output_tokens,
          idempotency_key: "pipeline:narrative_verification:nb#{@backbone.id}:ch#{chapter.id}:#{label}:" \
                           "#{sha[0, 12]}:#{SecureRandom.hex(4)}"
        )
      end
    end
  end
end
