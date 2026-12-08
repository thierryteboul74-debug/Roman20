# WI-1b : un événement en cours de construction, entre les passes (macro, épisodes, preuves) et l'enregistrement.
#  ref           : identifiant interne unique pendant la construction (« m-fogg-achete-elephant », « e12-3 »)
#  chapter       : position du chapitre où l'événement est raconté ; episode : rang de l'épisode dans ce chapitre
#  participants  : [{ name:, role: }] tels que les écrit le modèle (résolus en entités du graphe à l'enregistrement)
#  origins       : passes qui l'ont produit (macro, episode) ; summary_ids : résumés d'où il vient
#  seq           : rang dans la réponse de sa passe (ordre du récit à défaut de preuve)
#  known_ref     : passe épisodes, ref de l'événement structurant que le modèle dit reprendre (known_key)
#  macro_title   : titre de l'événement structurant quand la passe épisodes l'a précisé (traçabilité)
module Roman
  module Narrative
    EventCandidate = Struct.new(:ref, :title, :description, :event_type, :chapter, :episode, :participants, :place,
                                :importance, :time_label, :origins, :summary_ids, :seq, :known_ref, :macro_title,
                                keyword_init: true) do
      # Construit un candidat depuis un élément "events" d'une réponse (schéma EventPrompt.events_schema).
      def self.from_llm(item, ref:, chapter:, origin:, summary_ids:, seq:, episode: nil)
        participants = Array(item["characters"]).filter_map do |c|
          name = c["name"].to_s.squish
          { name: name, role: EventPrompt::ROLES.include?(c["role"]) ? c["role"] : "witness" } if name.present?
        end
        new(ref: ref, title: item["title"].to_s.squish.sub(/[\s.;:]+\z/, ""), description: item["description"].to_s.squish,
            event_type: NarrativeEvent::TYPES.include?(item["type"]) ? item["type"] : "action",
            chapter: chapter, episode: episode, participants: participants.uniq { |p| p[:name] },
            place: item["place"].to_s.squish.presence, importance: item["importance"].to_i.clamp(1, 5),
            time_label: item["time"].to_s.squish.truncate(120).presence,
            origins: [origin], summary_ids: Array(summary_ids).compact, seq: seq)
      end

      # Absorbe un candidat qui désigne le même événement (passe épisodes) : l'ancrage le plus précis l'emporte (son
      # chapitre, son épisode, et sa formulation, propre à ce moment du récit), les participants et les sources
      # s'additionnent.
      def absorb!(other, anchor: true)
        if anchor
          self.macro_title ||= title if origins.include?("macro")
          self.chapter = other.chapter
          self.episode = other.episode
          self.seq = other.seq
          self.title = other.title
          self.description = other.description
          self.event_type = other.event_type
        end
        known = participants.map { |p| p[:name] }
        self.participants += other.participants.reject { |p| known.include?(p[:name]) }
        self.importance = [importance, other.importance].max
        self.time_label ||= other.time_label
        self.place ||= other.place
        self.origins = (origins + other.origins).uniq
        self.summary_ids = (summary_ids + other.summary_ids).uniq
        self
      end
    end
  end
end
