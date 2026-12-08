# WI-1b, consolidation des candidats (Ruby, aucun appel IA ; docs/NARRATIVE_BACKBONE_PHASE0.md § 3.1) :
#  - un événement de la passe épisodes qui reprend la clé d'un événement structurant (known_key) l'enrichit :
#    ancrage sur l'épisode, participants et sources ajoutés ; une clé n'est reprise qu'une fois ;
#  - deux événements du même chapitre au titre presque identique sont fusionnés (le modèle a oublié la clé, ou
#    raconte deux fois le même fait) ;
#  - le résultat est rangé dans l'ordre provisoire du récit : chapitre, épisode, rang dans la réponse. L'ordre
#    définitif vient des citations (EventRegistry).
module Roman
  module Narrative
    class EventConsolidator
      SIMILARITY = 0.6 # indice de Jaccard des mots porteurs des titres (radicaux de 5 lettres)
      STEM = 5

      def self.merge(macro, episodes)
        new.merge(macro, episodes)
      end

      # macro : [EventCandidate] ; episodes : { position du chapitre => [EventCandidate] }
      def merge(macro, episodes)
        by_ref = macro.index_by(&:ref)
        claimed = Set.new
        merged = macro.dup
        episodes.sort.each do |position, list|
          local = []
          list.sort_by(&:seq).each do |candidate|
            target = by_ref[candidate.known_ref]
            target = nil if target && claimed.include?(target.ref)
            target ||= macro.find do |c|
              c.chapter == position && !claimed.include?(c.ref) && similar?(c, candidate)
            end
            if target
              target.absorb!(candidate)
              claimed << target.ref
            elsif (twin = local.find { |c| similar?(c, candidate) })
              twin.absorb!(candidate, anchor: false)
            else
              local << candidate
              merged << candidate
            end
          end
        end
        merged.sort_by { |c| [c.chapter, c.episode || 0, c.origins.include?("episode") ? 1 : 0, c.seq] }
      end

      def similar?(one, other) = self.class.similarity(one.title, other.title) >= SIMILARITY

      # Indice de Jaccard des mots porteurs (radicaux de STEM lettres) de deux titres.
      def self.similarity(title, other)
        a = words(title)
        b = words(other)
        return 0.0 if a.empty? || b.empty?

        (a & b).size.fdiv((a | b).size)
      end

      def self.words(title)
        Keys.slug(title, words: 50).split("-").select { |word| word.length >= 3 }.map { |word| word[0, STEM] }.to_set
      end
    end
  end
end
