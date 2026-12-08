# WI-1b, passe macro : le synopsis et les résumés de chapitres donnent les événements STRUCTURANTS du livre
# (docs/NARRATIVE_BACKBONE_PHASE0.md § 3.1). Identifier, pas justifier : la preuve vient de la passe de preuves.
# Le livre est traité par lots de chapitres successifs (un modèle « léger » retient moins d'événements sur un long
# texte) ; chaque lot reçoit les événements déjà retenus, dont les clés sont réservées.
module Roman
  module Narrative
    class MacroPass
      def self.call(backbone, material, gateway:, log:)
        new(backbone, material, gateway, log).call
      end

      def initialize(backbone, material, gateway, log)
        @backbone = backbone
        @material = material
        @gateway = gateway
        @log = log
        @settings = RomanAi.config.narrative
      end

      # Retourne [EventCandidate] dans l'ordre des réponses.
      def call
        batches.each_with_index.with_object([]) do |(chapters, index), known|
          parsed, = generate(prompt(chapters, known), index)
          found = parse(parsed, chapters, known)
          @log.call("Passe macro, lot #{index + 1}/#{batches.size} (ch. #{chapters.first.position} à " \
                    "#{chapters.last.position}) : #{found.size} événements structurants")
          known.concat(found)
        end
      end

      # Chapitres résumés, par lots de `macro.max_input_chars` caractères au plus (un chapitre n'est jamais coupé).
      def batches
        @batches ||= begin
          budget = @settings.events.macro.max_input_chars
          @material.chapters.select { |c| c.summary.present? }.each_with_object([[]]) do |chapter, groups|
            size = groups.last.sum { |c| chapter_text(c).length }
            groups << [] if groups.last.any? && size + chapter_text(chapter).length > budget
            groups.last << chapter
          end.reject(&:empty?)
        end
      end

      private

      def target(chapters)
        (chapters.size * @settings.events.macro.events_per_chapter).round.clamp([chapters.size, 12].min, 60)
      end

      def prompt(chapters, known)
        [
          "Livre : #{@material.book_label}",
          ("\nSynopsis du livre :\n#{@material.synopsis}" if @material.synopsis.present?),
          "\nPersonnages du livre :\n#{@material.characters_text}",
          (if known.any?
             "\nÉvénements déjà retenus pour les chapitres précédents (clés réservées) :\n" +
               known.map { |c| "- #{key_of(c)} — #{c.title} [ch. #{c.chapter}]" }.join("\n")
           end),
          "\nNombre d'événements demandés : environ #{target(chapters)}, pour les chapitres " \
          "#{chapters.first.position} à #{chapters.last.position}.",
          "\nRésumés des chapitres, dans l'ordre du récit :",
          chapters.map { |chapter| chapter_text(chapter) }.join("\n\n")
        ].compact.join("\n")
      end

      def chapter_text(chapter)
        text = "[ch. #{chapter.position}] #{chapter.title}\n#{chapter.summary}"
        chapter.time_markers.any? ? "#{text}\nRepères temporels : #{chapter.time_markers.join(' ; ')}" : text
      end

      def generate(prompt, index)
        sha = EventPrompt.sha256
        @gateway.complete_json_for_pipeline(
          run: @backbone.pipeline_run, purpose: "narrative_extraction", model: @settings.model,
          system: EventPrompt::MACRO_SYSTEM, prompt: prompt, schema: EventPrompt.macro_schema,
          max_tokens: @settings.events.macro.max_output_tokens,
          idempotency_key: "pipeline:narrative_extraction:nb#{@backbone.id}:macro#{index}:#{sha[0, 12]}:" \
                           "#{SecureRandom.hex(4)}"
        )
      end

      def parse(parsed, chapters, known)
        by_position = chapters.index_by(&:position)
        refs = known.to_h { |c| [key_of(c), c.ref] }
        Array(parsed["events"]).each_with_index.filter_map do |item, seq|
          chapter = by_position[item["chapter"].to_i]
          next if item["title"].to_s.squish.empty?

          unless chapter
            @log.call("Passe macro : chapitre #{item['chapter']} hors du lot, « #{item['title']} » ignoré")
            next
          end

          key = unique_key(item["key"].presence || item["title"], refs)
          candidate = EventCandidate.from_llm(item, ref: "m-#{key}", chapter: chapter.position, origin: "macro",
                                                    summary_ids: [chapter.summary_id], seq: seq)
          refs[key] = candidate.ref
          candidate
        end
      end

      def key_of(candidate) = candidate.ref.delete_prefix("m-")

      def unique_key(text, refs)
        base = Keys.slug(text).presence || "evenement"
        return base unless refs.key?(base)

        "#{base}-#{(2..).find { |n| !refs.key?("#{base}-#{n}") }}"
      end
    end
  end
end
