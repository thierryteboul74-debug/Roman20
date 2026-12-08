# WI-1b, passe épisodes : pour chaque chapitre, son résumé et ceux de ses épisodes (chunks macro) donnent ses
# événements, rattachés à un épisode (docs/NARRATIVE_BACKBONE_PHASE0.md § 3.1 et § 3.2). Le modèle reçoit les
# événements structurants des chapitres voisins et doit RÉUTILISER leur clé plutôt que les recréer.
# Un appel par chapitre, en parallèle (les chapitres sont indépendants une fois la passe macro faite).
module Roman
  module Narrative
    class EpisodePass
      NEIGHBOURS = (-1..1) # chapitres dont les événements structurants sont transmis (les résumés se chevauchent)

      def self.call(backbone, material, macro, gateway:, log:)
        new(backbone, material, macro, gateway, log).call
      end

      def initialize(backbone, material, macro, gateway, log)
        @backbone = backbone
        @material = material
        @macro = macro
        @gateway = gateway
        @log = log
        @settings = RomanAi.config.narrative
      end

      # Retourne { position du chapitre => [EventCandidate] } ; la clé structurante reprise est dans known_ref.
      def call
        chapters = @material.chapters.select { |c| c.episodes.any? }
        results = Roman::Parallel.map(chapters, concurrency: @settings.concurrency) do |chapter|
          [chapter.position, events_of(chapter)]
        end.to_h
        @log.call("Passe épisodes : #{results.values.sum(&:size)} événements dans #{results.size} chapitres")
        results
      end

      private

      def events_of(chapter)
        known = @macro.select { |c| NEIGHBOURS.cover?(c.chapter - chapter.position) }
        refs = known.to_h { |c| [c.ref.delete_prefix("m-"), c.ref] }
        parsed, = generate(chapter, prompt(chapter, known))
        by_index = chapter.episodes.index_by(&:index)
        Array(parsed["events"]).each_with_index.filter_map do |item, seq|
          next if item["title"].to_s.squish.empty?

          episode = by_index[item["episode"].to_i]
          EventCandidate.from_llm(item, ref: "e#{chapter.position}-#{seq + 1}", chapter: chapter.position,
                                        episode: episode&.index, origin: "episode",
                                        summary_ids: [chapter.summary_id, episode&.summary_id], seq: seq)
                        .tap { |candidate| candidate.known_ref = refs[Keys.slug(item["known_key"])] }
        end
      end

      def prompt(chapter, known)
        episodes = chapter.episodes.map do |episode|
          text = "[épisode #{episode.index}] #{episode.summary}"
          episode.time_markers.any? ? "#{text}\nRepères temporels : #{episode.time_markers.join(' ; ')}" : text
        end
        [
          "Livre : #{@material.book_label}",
          "Chapitre : [ch. #{chapter.position}] #{chapter.title}",
          ("\nRésumé du chapitre :\n#{chapter.summary}" if chapter.summary.present?),
          ("Repères temporels : #{chapter.time_markers.join(' ; ')}" if chapter.time_markers.any?),
          "\nÉpisodes du chapitre, dans l'ordre du récit :\n#{episodes.join("\n\n")}",
          (if known.any?
             "\nÉvénements structurants déjà connus (chapitres voisins) :\n" +
               known.map { |c| "- #{c.ref.delete_prefix('m-')} — #{c.title} [ch. #{c.chapter}]" }.join("\n")
           end),
          "\nPersonnages du livre :\n#{@material.characters_text}"
        ].compact.join("\n")
      end

      def generate(chapter, prompt)
        sha = EventPrompt.sha256
        @gateway.complete_json_for_pipeline(
          run: @backbone.pipeline_run, purpose: "narrative_extraction", model: @settings.model,
          system: EventPrompt::EPISODE_SYSTEM, prompt: prompt, schema: EventPrompt.episode_schema,
          max_tokens: @settings.events.episodes.max_output_tokens,
          idempotency_key: "pipeline:narrative_extraction:nb#{@backbone.id}:ch#{chapter.id}:#{sha[0, 12]}:" \
                           "#{SecureRandom.hex(4)}"
        )
      end
    end
  end
end
