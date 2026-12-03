# Navigation dans le Knowledge Graph actif (étape 4.5), sans appel API :
#  - facts         : relations touchant les entités de la question, d'abord celles qui les RELIENT ;
#  - timeline      : preuves des relations entre entités citées, dans l'ordre du récit (évolution d'une relation) ;
#  - itinerary     : lieux rejoints / occupés par un personnage (se_rend_a, est_localise_a), dans l'ordre du récit ;
#  - chapter_ranks : chapitres où les entités citées apparaissent ensemble (choix des résumés de chapitres).
module Roman
  module Rag
    class GraphNavigator
      TRAVEL_PREDICATES = %w[se_rend_a est_localise_a].freeze
      Step = Struct.new(:label, :chapter, :position, :text, keyword_init: true)

      attr_reader :graph

      def initialize(graph)
        @graph = graph
      end

      def facts(entity_ids, limit: 8)
        return [] if entity_ids.empty?

        between = Relation.sanitize_sql_array(
          ["CASE WHEN subject_entity_id IN (:ids) AND object_entity_id IN (:ids) THEN 0 ELSE 1 END",
           { ids: entity_ids }]
        )
        @graph.relations.where(subject_entity_id: entity_ids).or(@graph.relations.where(object_entity_id: entity_ids))
              .includes(:subject_entity, :object_entity, :predicate, :relation_evidences)
              .order(Arel.sql(between), confidence_score: :desc).limit(limit).to_a
      end

      # Preuves des relations entre au moins deux entités citées, réparties sur tout le récit.
      def timeline(entity_ids, limit: 10)
        return [] if entity_ids.size < 2

        evidences = RelationEvidence.joins(:relation, chunk: :chapter)
                                    .where(graph_version_id: @graph.id,
                                           relations: { subject_entity_id: entity_ids, object_entity_id: entity_ids })
                                    .includes(relation: %i[subject_entity object_entity predicate], chunk: :chapter)
                                    .order("chunks.start_char").to_a
        spread(evidences, limit).map do |e|
          r = e.relation
          Step.new(label: "#{r.subject_entity.name} — #{r.predicate.label} → #{r.object_entity.name}",
                   chapter: e.chunk.chapter&.title, position: e.chunk.start_char, text: e.quote)
        end
      end

      # Lieux successifs d'un personnage, dédoublonnés (deux mentions consécutives du même lieu = une étape).
      def itinerary(entity_id, limit: 40)
        evidences = RelationEvidence.joins(relation: :predicate).joins(chunk: :chapter)
                                    .where(graph_version_id: @graph.id,
                                           relations: { subject_entity_id: entity_id },
                                           predicates: { code: TRAVEL_PREDICATES })
                                    .includes(relation: :object_entity, chunk: :chapter).order("chunks.start_char").to_a
        steps = evidences.each_with_object([]) do |e, list|
          place = e.relation.object_entity
          next if place.entity_type != "location" || list.last&.label == place.name

          list << Step.new(label: place.name, chapter: e.chunk.chapter&.title, position: e.chunk.start_char,
                           text: e.quote)
        end
        spread(steps, limit)
      end

      # Chapitres classés par co-présence des entités (minimum des mentions par entité).
      def chapter_ranks(entity_ids, limit: 10)
        return [] if entity_ids.empty?

        counts = EntityMention.joins(:chunk).where(graph_version_id: @graph.id, entity_id: entity_ids)
                              .group("chunks.chapter_id", :entity_id).count
        by_chapter = counts.each_with_object(Hash.new { |h, k| h[k] = {} }) { |((ch, ent), n), h| h[ch][ent] = n }
        by_chapter.reject { |ch, _| ch.nil? }
                  .map { |ch, per| [ch, entity_ids.map { |id| per.fetch(id, 0) }.min] }
                  .select { |_, score| score.positive? }.sort_by { |_, score| -score }.first(limit).map(&:first)
      end

      # Personnage principal du graphe (le plus mentionné) : sujet par défaut d'un itinéraire.
      def protagonist_id
        EntityMention.joins(:entity).where(graph_version_id: @graph.id, entities: { entity_type: "character" })
                     .group(:entity_id).order(Arel.sql("count(*) DESC")).limit(1).pluck(:entity_id).first
      end

      private

      # Échantillon régulier sur tout le récit (garde le début et la fin).
      def spread(items, limit)
        return items if items.size <= limit

        step = (items.size - 1).to_f / (limit - 1)
        Array.new(limit) { |i| items[(i * step).round] }
      end
    end
  end
end
