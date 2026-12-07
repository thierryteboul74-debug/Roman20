# Personnages proposés dans le sélecteur de persona du chat (« Personnage ▾ ») :
#  1. ceux de la conversation, du plus évoqué au moins évoqué (entités des questions déjà posées : journal
#     d'exploration, question_asked) ;
#  2. puis les personnages principaux du livre (nombre de mentions).
# Avec un marque-page actif, un personnage qui n'apparaît qu'après le chapitre lu n'est pas proposé (son nom
# seul serait un spoiler) et l'importance est mesurée sur les chapitres lus. Aucun appel IA.
module Roman
  module Rag
    class PersonaCharacters
      def initialize(chat, graph)
        @chat = chat
        @graph = graph
        # Portée de lecture d'un personnage (même si la persona actuelle est l'Auteur, sans marque-page)
        limit = Perspective.guard_active?(chat) ? Perspective.reading_limit_for(chat.user, chat.book) : nil
        @perspective = Perspective.new(kind: "character", reading_limit: limit)
      end

      # [[Entity, :conversation | :main], …]
      def call(limit: 12)
        mentions = mention_counts
        known = mentions.keys.to_set
        from_chat = conversation_ids.select { |id| known.include?(id) }
        main = mentions.sort_by { |id, count| [-count, id] }.map(&:first) - from_chat
        ids = (from_chat + main).first(limit)
        entities = @graph.entities.where(id: ids).index_by(&:id)
        ids.filter_map { |id| entities[id] && [entities[id], from_chat.include?(id) ? :conversation : :main] }
      end

      private

      # Personnages du graphe et leur nombre de mentions (dans les chapitres lus si le marque-page s'applique)
      def mention_counts
        scope = EntityMention.where(graph_version_id: @graph.id,
                                    entity_id: @graph.entities.where(entity_type: "character").select(:id))
        allowed = @perspective.allowed_chapter_ids(@graph.corpus_version)
        scope = scope.where(chunk_id: Chunk.where(chapter_id: allowed).select(:id)) if allowed
        scope.group(:entity_id).count
      end

      def conversation_ids
        ExplorationEvent.where(chat: @chat, kind: "question_asked", graph_version: @graph).pluck(:payload)
                        .flat_map { |payload| Array(payload["entity_ids"]) }.map(&:to_i).tally
                        .sort_by { |id, count| [-count, id] }.map(&:first)
      end
    end
  end
end
