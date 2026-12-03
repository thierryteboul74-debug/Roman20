# API JSON de la page SANDPIT : exploration PROGRESSIVE du Knowledge Graph actif (utilisateurs connectés).
#  GET /api/v1/works/:work_id/graph?types=character,location&nodes=25&edges=60&min_confidence=50
#      -> les entités les plus mentionnées (types filtrés) et les liens les plus sûrs ENTRE elles.
#  GET /api/v1/works/:work_id/graph/entities/:id?types=…&limit=8&min_confidence=…
#      -> détail d'une entité (alias, description, chapitres) et ses N meilleurs liens (voisins à ajouter).
#      + questions déjà résolues sur cette entité (les siennes, et celles d'autres lecteurs réutilisées
#        au moins une fois) : les reposer resservira la réponse conservée, sans nouveau calcul.
#  GET /api/v1/works/:work_id/graph/timeline
#      -> frise du livre : par chapitre, mentions, entités distinctes et relations prouvées.
#
# Filtre par CHAPITRES (frise) : chapter_from / chapter_to (positions, bornes incluses).
#  - entités : seulement celles mentionnées dans ces chapitres ; compteurs limités à ces chapitres ;
#  - relations : seulement celles qui ont au moins une PREUVE (citation) dans ces chapitres.
#  « Un chapitre » = from = to ; « marque-page jusqu'au chapitre N » = to seul.
module Api
  module V1
    class GraphsController < BaseController
      before_action :set_graph

      def show
        types = selected_types
        mentions = mention_counts(@graph.entities.where(entity_type: types).select(:id))
        ids = mentions.sort_by { |_, n| -n }.first(int(:nodes, 25, 1, 150)).map(&:first)
        relations = base_relations.where(subject_entity_id: ids, object_entity_id: ids)
                                  .order(confidence_score: :desc).limit(int(:edges, 60, 0, 400))
        render json: { graph_id: @graph.id, scope: scope_json, types: type_counts, nodes: nodes_json(ids, mentions),
                       edges: relations.map { |r| edge_json(r) } }
      end

      def entity
        entity = @graph.entities.find(params[:id])
        relations = relations_of(entity).joins("JOIN entities o ON o.id = CASE WHEN relations.subject_entity_id = " \
                                               "#{entity.id.to_i} THEN relations.object_entity_id " \
                                               "ELSE relations.subject_entity_id END")
                                        .where(o: { entity_type: selected_types })
                                        .includes(:relation_evidences).order(confidence_score: :desc)
                                        .limit(int(:limit, 8, 1, 50)).to_a
        neighbor_ids = relations.flat_map { |r| [r.subject_entity_id, r.object_entity_id] }.uniq
        mentions = mention_counts(neighbor_ids + [entity.id])
        render json: {
          scope: scope_json,
          entity: { id: entity.id, name: entity.name, type: entity.entity_type, description: entity.description,
                    mentions: mentions[entity.id].to_i, degree: relations_of(entity).count,
                    aliases: entity.entity_aliases.order(mention_count: :desc).limit(12)
                                   .map { |a| { alias: a.display_alias, mentions: a.mention_count, ambiguous: a.is_ambiguous } },
                    chapters: chapter_distribution(entity) },
          nodes: nodes_json(neighbor_ids, mentions),
          edges: relations.map { |r| edge_json(r, evidence: true) },
          questions: resolved_questions(entity)
        }
      end

      # Frise du livre : une entrée par chapitre, dans l'ordre (indépendante du filtre de chapitres).
      def timeline
        mentions = EntityMention.joins(:chunk).where(graph_version_id: @graph.id)
        by_chapter = mentions.group("chunks.chapter_id").count
        entities = mentions.group("chunks.chapter_id").distinct.count(:entity_id)
        relations = RelationEvidence.joins(:chunk).where(graph_version_id: @graph.id)
                                    .group("chunks.chapter_id").distinct.count(:relation_id)
        render json: {
          chapters: @graph.corpus_version.chapters.order(:position).map do |c|
            { position: c.position, title: c.title, preamble: c.preamble?, mentions: by_chapter.fetch(c.id, 0),
              entities: entities.fetch(c.id, 0), relations: relations.fetch(c.id, 0) }
          end
        }
      end

      private

      def set_graph
        book = Book.find(params[:work_id])
        @graph = book.active_graph_version or raise ActiveRecord::RecordNotFound, "aucun graphe actif"
      end

      def int(key, default, min, max) = (params[key].presence || default).to_i.clamp(min, max)

      def selected_types
        types = params[:types].to_s.split(",") & Entity::TYPES
        types.presence || Entity::TYPES
      end

      # --- Filtre par chapitres ----------------------------------------------------------------------

      def chapter_filter? = params[:chapter_from].present? || params[:chapter_to].present?

      def scoped_chapters
        chapters = @graph.corpus_version.chapters
        chapters = chapters.where(position: params[:chapter_from].to_i..) if params[:chapter_from].present?
        chapters = chapters.where(position: ..params[:chapter_to].to_i) if params[:chapter_to].present?
        chapters
      end

      def scoped_chunk_ids
        @scoped_chunk_ids ||= Chunk.where(corpus_version_id: @graph.corpus_version_id,
                                          chapter_id: scoped_chapters.select(:id)).pluck(:id).to_set
      end

      def scope_json
        return nil unless chapter_filter?

        positions = scoped_chapters.order(:position).to_a
        { from: positions.first&.position, to: positions.last&.position,
          from_title: positions.first&.title, to_title: positions.last&.title }
      end

      # --- Requêtes ----------------------------------------------------------------------------------

      def base_relations
        relations = @graph.relations.where(confidence_score: params[:min_confidence].to_f..).includes(:predicate)
        return relations unless chapter_filter?

        relations.where(id: RelationEvidence.where(graph_version_id: @graph.id, chunk_id: scoped_chunk_ids.to_a)
                                            .select(:relation_id))
      end

      def relations_of(entity)
        base_relations.where(subject_entity_id: entity.id).or(base_relations.where(object_entity_id: entity.id))
      end

      def mention_counts(ids)
        scope = EntityMention.where(graph_version_id: @graph.id, entity_id: ids)
        scope = scope.where(chunk_id: scoped_chunk_ids.to_a) if chapter_filter?
        scope.group(:entity_id).count
      end

      # Nombre d'entités par type (dans les chapitres choisis s'il y a un filtre).
      def type_counts
        return @graph.entities.group(:entity_type).count unless chapter_filter?

        EntityMention.joins(:entity).where(graph_version_id: @graph.id, chunk_id: scoped_chunk_ids.to_a)
                     .group("entities.entity_type").distinct.count(:entity_id)
      end

      def nodes_json(ids, mentions)
        @graph.entities.where(id: ids).map do |e|
          { id: e.id, name: e.name, type: e.entity_type, mentions: mentions[e.id].to_i }
        end
      end

      def edge_json(relation, evidence: false)
        json = { id: relation.id, source: relation.subject_entity_id, target: relation.object_entity_id,
                 predicate: relation.predicate.code, label: relation.predicate.label,
                 confidence: relation.confidence_score.to_f.round(1), assertion: relation.assertion_type,
                 evidences: relation.score_corroboration.to_i }
        if evidence
          evidences = relation.relation_evidences.to_a
          evidences = evidences.select { |e| scoped_chunk_ids.include?(e.chunk_id) } if chapter_filter?
          json[:quotes] = evidences.first(3).map { |e| { text: e.quote, chunk_id: e.chunk_id } }
        end
        json
      end

      RESOLVED_LIMIT = 6

      # Questions déjà résolues citant l'entité, sur le graphe actif : celles du lecteur (journal d'exploration),
      # puis les réponses partagées déjà resservies au moins une fois (questions fréquentes, donc peu
      # personnelles ; l'auteur n'est jamais indiqué).
      def resolved_questions(entity)
        mine = ExplorationEvent.where(user: current_user, book_id: @graph.book_id, graph_version: @graph,
                                      kind: "question_asked")
                               .where("payload->'entity_ids' @> ?", [entity.id].to_json)
                               .order(id: :desc).limit(RESOLVED_LIMIT).filter_map { |e| e.payload["question"] }
        shared = AnswerRecord.servable(@graph, Roman::Rag::Answerer.prompt_sha256)
                             .where("payload->'entity_order' @> ?", [entity.id].to_json).where(reuse_count: 1..)
                             .order(reuse_count: :desc).limit(RESOLVED_LIMIT).pluck(:question, :reuse_count)
        seen = Set.new
        list = mine.map { |q| { question: q, mine: true, reuses: nil } } +
               shared.map { |q, n| { question: q, mine: false, reuses: n } }
        list.select { |item| seen.add?(Roman::TextNormalizer.normalize(item[:question])) }.first(RESOLVED_LIMIT)
      end

      # Mentions par chapitre sur TOUS les chapitres du corpus, dans l'ordre du récit (0 si absente) :
      # la frise montre quand l'entité apparaît, disparaît ou revient.
      def chapter_distribution(entity)
        counts = EntityMention.joins(:chunk).where(graph_version_id: @graph.id, entity_id: entity.id)
                              .group("chunks.chapter_id").count
        @graph.corpus_version.chapters.order(:position).map do |chapter|
          { position: chapter.position, title: chapter.title, preamble: chapter.preamble?,
            mentions: counts.fetch(chapter.id, 0) }
        end
      end
    end
  end
end
