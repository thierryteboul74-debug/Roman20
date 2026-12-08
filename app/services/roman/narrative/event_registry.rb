# WI-1b : registre des événements d'un backbone en construction (docs/NARRATIVE_BACKBONE_PHASE0.md § 3 et § 4.1).
#   passe macro (structurants) -> passe épisodes -> consolidation (Ruby) -> passe de preuves -> enregistrement.
#
# Règles d'enregistrement :
#  - verified : une citation exacte du texte confirme l'événement ; si le texte démentait le résumé, c'est la
#    version corrigée qui est enregistrée (la version d'origine reste dans sources.correction) ;
#  - rejected : le texte dément l'événement sans correction possible (conservé pour la traçabilité, jamais présenté) ;
#  - proposed : aucune citation trouvée ; l'événement n'est jamais présenté comme un fait du roman.
#  - narrative_order : position de la citation dans le texte (à défaut : épisode, puis rang dans la réponse) ;
#    story_order : idem, sauf analepse : quand le texte raconte un fait après coup, la passe de preuves désigne
#    l'événement raconté avant lui qui se produit pourtant après ; il est replacé juste avant celui-ci.
#  - doublons : deux événements prouvés par le même passage du texte n'en font qu'un (le plus important) ; un
#    événement sans citation, presque identique à un événement prouvé du même chapitre ou d'un chapitre voisin
#    (même type, un agent commun), est fondu dans celui-ci (les résumés se recouvrent).
#  - participants : noms résolus en entités du graphe (ParticipantResolver), le lieu avec le rôle « location » ;
#    les noms non résolus restent dans sources.unresolved.
#
# Idempotent : un registre déjà écrit n'est pas refait. Les résultats intermédiaires ne sont pas stockés : après une
# interruption, les passes sont rejouées depuis le cache de la passerelle (coût nul) et le registre est écrit en une
# seule transaction.
module Roman
  module Narrative
    class EventRegistry
      # Version des règles Ruby d'enregistrement (fusions, doublons, ordres, analepses, recherche des citations) :
      # elle fait partie de l'empreinte du backbone. À changer à chaque modification de ces règles : un nouveau
      # backbone est construit, les réponses déjà payées sont rejouées par le cache (coût nul).
      RULES_VERSION = "event-rules/2"
      CONFIDENCE = { "verified" => 90, "corrected" => 75, "proposed" => 40, "rejected" => 10 }.freeze
      ROLE_PRIORITY = %w[agent patient witness].freeze
      DUPLICATE_SIMILARITY = 0.4 # titres d'un doublon non prouvé (EventConsolidator.similarity)

      def self.call(backbone, gateway: Roman::Ai::Gateway.new, log: ->(_msg) {})
        new(backbone, gateway, log).call
      end

      def initialize(backbone, gateway, log)
        @backbone = backbone
        @graph = backbone.graph_version
        @gateway = gateway
        @log = log
      end

      # Retourne le bilan { total:, verified:, corrected:, proposed:, rejected:, flashbacks:, unresolved: }.
      def call
        return stats if @backbone.narrative_events.exists?

        material = StoryMaterial.new(@graph)
        if material.chapters.empty?
          @log.call("Registre des événements : aucun chapitre résumé, rien à faire")
          return stats
        end

        macro = MacroPass.call(@backbone, material, gateway: @gateway, log: @log)
        episodes = EpisodePass.call(@backbone, material, macro, gateway: @gateway, log: @log)
        candidates = EventConsolidator.merge(macro, episodes)
        checks = EvidencePass.call(@backbone, material, candidates, gateway: @gateway, log: @log)
        drafts = candidates.map { |c| draft(c, checks[c.ref], material) }
        drafts = order(merge_unproven_duplicates(merge_same_quote(drafts)))
        persist!(drafts)
        stats.tap { |s| @log.call("Registre des événements : #{s.map { |k, v| "#{k} #{v}" }.join(', ')}") }
      end

      private

      def stats
        events = @backbone.narrative_events.to_a
        { total: events.size, verified: events.count { |e| e.validation_status == "verified" },
          corrected: events.count { |e| e.sources["verification"] == "corrected" },
          proposed: events.count { |e| e.validation_status == "proposed" },
          rejected: events.count { |e| e.validation_status == "rejected" },
          flashbacks: events.count(&:flashback?),
          unresolved: events.sum { |e| Array(e.sources["unresolved"]).size } }
      end

      # Applique le verdict de la passe de preuves à un candidat.
      def draft(candidate, check, material)
        check ||= EvidencePass::Check.new(verdict: "not_found")
        draft = { candidate: candidate, title: candidate.title, description: candidate.description,
                  participants: candidate.participants, verification: check.verdict, status: "proposed",
                  before_ref: check.before_ref }
        case check.verdict
        when "supported"
          draft.merge!(status: "verified", evidence: evidence(check, "supported"))
        when "contradicted"
          if check.correction
            draft.merge!(status: "verified", verification: "corrected", evidence: evidence(check, "supported"),
                         correction: { title: candidate.title, description: candidate.description },
                         title: check.correction[:title], description: check.correction[:description],
                         participants: corrected(candidate.participants, check.correction[:agents]))
          else
            draft.merge!(status: "rejected", evidence: evidence(check, "contradicted"))
          end
        end
        draft.merge(position(draft, check, material))
      end

      # Une citation, un événement : parmi les événements dont les citations se chevauchent dans le même passage, le
      # prouvé le plus important (puis le premier) est gardé, les autres y sont notés comme doublons.
      def merge_same_quote(drafts)
        quoted = drafts.select { |d| d[:evidence] }
                       .sort_by { |d| [d[:status] == "verified" ? 0 : 1, -d[:candidate].importance, d[:candidate].seq] }
        kept = []
        dropped = Set.new
        quoted.each do |d|
          twin = kept.find { |k| overlap?(k[:evidence], d[:evidence]) }
          next kept << d unless twin

          (twin[:duplicates] ||= []) << { title: d[:title], chapter: d[:chapter].position }
          dropped << d.object_id
        end
        drafts.reject { |d| dropped.include?(d.object_id) }
      end

      def overlap?(one, other)
        one[:chunk_id] == other[:chunk_id] && one[:start_char] < other[:end_char] && other[:start_char] < one[:end_char]
      end

      # Fond les événements sans preuve dans un événement prouvé presque identique (même chapitre ou chapitre voisin,
      # même type, un agent commun) : les résumés d'un chapitre reprennent souvent la fin du précédent.
      def merge_unproven_duplicates(drafts)
        proven = drafts.select { |d| d[:status] == "verified" }
        drafts.reject do |d|
          next false unless d[:status] == "proposed"

          twin = proven.find { |p| duplicate?(p, d) }
          (twin[:duplicates] ||= []) << { title: d[:title], chapter: d[:chapter].position } if twin
          twin
        end
      end

      def duplicate?(proven, other)
        (proven[:chapter].position - other[:chapter].position).abs <= 1 &&
          proven[:candidate].event_type == other[:candidate].event_type &&
          agents(proven).intersect?(agents(other)) &&
          EventConsolidator.similarity(proven[:title], other[:title]) >= DUPLICATE_SIMILARITY
      end

      def agents(draft)
        draft[:participants].select { |p| p[:role] == "agent" }.map { |p| TextNormalizer.normalize(p[:name]) }
      end

      def evidence(check, verdict)
        { chunk_id: check.passage.chunk_id, quote: check.match.text, start_char: check.match.start,
          end_char: check.match.end, verdict: verdict, llm_call: check.llm_call }
      end

      # Les agents corrigés remplacent les agents d'origine ; les autres participants restent.
      def corrected(participants, agents)
        return participants if agents.empty?

        kept = participants.reject { |p| p[:role] == "agent" || agents.include?(p[:name]) }
        agents.map { |name| { name: name, role: "agent" } } + kept
      end

      # Ancrage dans le texte : la citation si elle existe, sinon l'épisode, sinon le début du chapitre.
      def position(draft, check, material)
        chapter = material.chapter_at(draft[:candidate].chapter)
        if draft[:evidence]
          return { chapter: chapter, episode_chunk_id: check.passage.episode_chunk_id,
                   offset: check.passage.start_char + check.match.start }
        end

        episode = chapter.episodes.find { |e| e.index == draft[:candidate].episode }
        { chapter: chapter, episode_chunk_id: episode&.chunk_id,
          offset: episode ? episode_start(episode.chunk_id) : chapter_start(chapter, material) }
      end

      def episode_start(chunk_id)
        (@episode_starts ||= {})[chunk_id] ||= Chunk.where(id: chunk_id).pick(:start_char).to_i
      end

      def chapter_start(chapter, material)
        (@chapter_starts ||= {})[chapter.id] ||= material.passages(chapter).first&.start_char.to_i
      end

      # Ordre du récit (chapitre, position dans le texte, rang), puis ordre de l'histoire : une analepse est
      # replacée juste avant l'événement qu'elle précède, s'il est raconté avant elle.
      def order(drafts)
        drafts = drafts.sort_by { |d| [d[:chapter].position, d[:offset], d[:candidate].seq] }
        drafts.each_with_index { |d, i| d[:narrative_order] = i + 1 }
        by_ref = drafts.index_by { |d| d[:candidate].ref }
        story = drafts.dup
        drafts.each do |d|
          target = by_ref[d[:before_ref]]
          next unless target && target[:narrative_order] < d[:narrative_order]

          story.delete(d)
          story.insert(story.index(target), d)
          d[:flashback_of] = target
        end
        story.each_with_index { |d, i| d[:story_order] = i + 1 }
        taken = Set.new
        drafts.each { |d| d[:stable_key] = Keys.stable_key(d[:chapter].position, d[:title], taken) }
        drafts
      end

      def persist!(drafts)
        resolver = ParticipantResolver.new(@graph)
        NarrativeEvent.transaction do
          drafts.each do |d|
            participants, unresolved = participants(d, resolver)
            event = NarrativeEvent.create!(attributes(d, unresolved))
            participants.each do |entity_id, role|
              NarrativeParticipant.create!(narrative_backbone: @backbone, narrative_event: event,
                                           graph_version: @graph, entity_id: entity_id, role: role)
            end
            next unless d[:evidence]

            NarrativeEvidence.create!(d[:evidence].merge(narrative_backbone: @backbone, narrative_event: event,
                                                         corpus_version_id: @backbone.corpus_version_id))
          end
        end
      end

      def attributes(draft, unresolved)
        candidate = draft[:candidate]
        sources = { origins: candidate.origins, summary_ids: candidate.summary_ids,
                    verification: draft[:verification], place: candidate.place, unresolved: unresolved,
                    duplicates: draft[:duplicates], macro_title: candidate.macro_title,
                    correction: draft[:correction], flashback: draft[:flashback_of]&.dig(:stable_key) }.compact_blank
        { narrative_backbone: @backbone, corpus_version_id: @backbone.corpus_version_id,
          stable_key: draft[:stable_key], title: draft[:title].truncate(200), description: draft[:description].truncate(1500),
          event_type: candidate.event_type, chapter_id: draft[:chapter].id, episode_chunk_id: draft[:episode_chunk_id],
          narrative_order: draft[:narrative_order], story_order: draft[:story_order],
          story_time_label: candidate.time_label, importance: candidate.importance,
          confidence: CONFIDENCE.fetch(draft[:verification] == "corrected" ? "corrected" : draft[:status]),
          validation_status: draft[:status], sources: sources }
      end

      # [[entity_id, role]] (un rôle par entité, le plus actif ; le lieu en plus) et les noms non résolus.
      def participants(draft, resolver)
        unresolved = []
        roles = {}
        draft[:participants].each do |p|
          id = resolver.resolve(p[:name])
          next unresolved << p[:name] unless id

          current = roles[id]
          roles[id] = p[:role] if current.nil? || ROLE_PRIORITY.index(p[:role]) < ROLE_PRIORITY.index(current)
        end
        list = roles.to_a
        if (place = draft[:candidate].place)
          id = resolver.resolve(place, location: true)
          id ? list << [id, "location"] : unresolved << place
        end
        [list.uniq, unresolved.uniq]
      end
    end
  end
end
