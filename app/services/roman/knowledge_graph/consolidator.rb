# Étape 5 : consolidation DÉTERMINISTE (aucun appel API) des extractions validées en un graphe.
# Stratégie deterministic-v4 (la v1 fusionnait en cascade via des alias erronés du LLM ; la v2
# laissait des doublons « Mr. Fogg » / « inspecteur Fix » ; la v3 laissait « Seldon » à part de
# « Hari Seldon » dès qu'un second porteur du nom apparaissait, même cité une seule fois) :
#  - un alias (et ses mentions) n'est gardé que s'il partage un mot significatif avec le nom de l'entité
#    (« Mr. Fogg » pour « Phileas Fogg » oui ; « Mr. Fogg » pour « Passepartout », « île » pour « Hong-Kong » non) ;
#  - type d'un nom = type majoritaire dans les extractions ;
#  - fusion si mêmes mots distinctifs (titres ignorés : « Mr. Fogg » = « sieur Fogg » = « Fogg »), ou si
#    ces mots sont inclus dans ceux d'UN SEUL autre nom du même type (« Fogg » ⊂ « Phileas Fogg ») ;
#    en cas d'ambiguïté (« Fogg » ⊂ « Phileas Fogg » et « Helen Fogg »), fusion seulement avec un porteur
#    DOMINANT, pour les personnages seulement : cité au moins DOMINANCE_RATIO fois plus que tous les autres réunis (« Seldon » rejoint
#    « Hari Seldon », 39 occurrences, et non « Cassandre Seldon », 1) ; sinon, pas de fusion ;
#  - alias normalisés (entity_aliases), marqués ambigus s'ils désignent plusieurs entités ;
#  - mentions et preuves avec leur provenance (chunk_extraction) ;
#  - relations dédoublonnées, score E/P/C/X calculé (formule en base).
# Les entités sans aucune mention retrouvée sont écartées (exigence de finalisation).
module Roman
  module KnowledgeGraph
    class Consolidator
      ASSERTION_RANK = { "explicit" => 3, "inferred" => 2, "interpreted" => 1 }.freeze
      NATURE_SCORE = { "explicit" => 100, "inferred" => 60, "interpreted" => 30 }.freeze
      # Nom court ambigu : rattaché au porteur dominant s'il est cité au moins 5 fois plus que les autres
      # réunis, et au moins 3 fois (en nombre d'extractions).
      DOMINANCE_RATIO = 5
      DOMINANCE_MIN_OCCURRENCES = 3
      # Convention propre aux personnes (le nom seul désigne le porteur principal) ; pour les lieux et les
      # notions, « Bretagne » n'est pas « Grande-Bretagne », ni « Homo » « Homo sapiens ».
      DOMINANCE_TYPE = "character"

      def self.call(graph)
        new(graph).call
      end

      def initialize(graph)
        @graph = graph
        @predicates = Predicate.where(active: true).index_by(&:code)
      end

      def call
        extractions = @graph.chunk_extractions.where(status: "succeeded").includes(:chunk).to_a
        items = extractions.flat_map { |ex| ex.result["entities"].map { |e| e.merge("extraction" => ex) } }
        groups = group_entities(items)
        Entity.transaction do
          entity_for = create_entities(groups)
          create_relations(extractions, entity_for)
        end
        { entities: @graph.entities.count, relations: @graph.relations.count }
      end

      private

      STOPWORDS = %w[le la les l d de du des un une et en au aux mr mrs m sir monsieur madame mistress miss master lord].freeze
      # Titres et fonctions : ils ne distinguent pas une entité (« inspecteur Fix » = « Fix »).
      TITLES = %w[sieur inspecteur agent detective policeman colonel capitaine commandant general brigadier juge
                  consul docteur reverend gentleman seigneur].freeze

      def tokens(text)
        words = TextNormalizer.normalize(text).split
        (words - STOPWORDS - TITLES).presence || (words - STOPWORDS).presence || words
      end

      def compatible?(surface, name) = tokens(surface).intersect?(tokens(name).select { |t| t.length >= 2 })

      # Nettoie chaque entité extraite : alias et mentions incompatibles avec son nom sont écartés.
      def clean(items)
        items.filter_map do |item|
          name = item["name"]
          mentions = item["mentions"].select { |m| compatible?(m["surface"], name) }
          next if mentions.empty? || TextNormalizer.normalize(name).empty?

          item.merge("aliases" => item["aliases"].select { |a| compatible?(a, name) }, "mentions" => mentions,
                     "key" => TextNormalizer.normalize(name))
        end
      end

      # Union-find : mêmes mots distinctifs (« Mr. Fogg » = « Fogg »), puis inclusion des mots d'un nom dans
      # ceux d'un autre (« Fogg » ⊂ « Phileas Fogg »), non ambiguë ou au profit d'un porteur dominant.
      def group_entities(raw_items)
        items = clean(raw_items)
        type_of = items.group_by { |i| i["key"] }.transform_values do |group|
          group.map { |i| i["type"] }.tally.max_by { |type, count| [count, type] }.first
        end
        parent = type_of.keys.index_with { |k| k }
        find = ->(k) { parent[k] == k ? k : (parent[k] = find.call(parent[k])) }
        occurrences = items.map { |i| i["key"] }.tally
        token_sets = type_of.keys.index_with { |k| tokens(k).to_set }
        token_sets.keys.group_by { |k| [type_of[k], token_sets[k]] }.each_value do |same|
          same.drop(1).each { |k| parent[find.call(k)] = find.call(same.first) }
        end
        type_of.keys.sort_by { |k| -token_sets[k].size }.each do |key|
          next if token_sets[key].none? { |t| t.length >= 3 }

          supersets = token_sets.select do |other, set|
            type_of[other] == type_of[key] && token_sets[key] < set
          end
          roots = supersets.keys.map { |other| find.call(other) }.uniq
          target = if roots.size <= 1 then roots.first
                   elsif type_of[key] == DOMINANCE_TYPE then dominant_root(roots, occurrences, find)
                   end
          parent[find.call(key)] = target if target && target != find.call(key)
        end
        items.each { |i| i["type"] = type_of[i["key"]] }
        items.group_by { |i| find.call(i["key"]) }.values
      end

      # Parmi plusieurs groupes candidats, celui qui domine nettement (en occurrences cumulées), ou nil.
      def dominant_root(roots, occurrences, find)
        weight = roots.index_with do |root|
          occurrences.sum { |key, count| find.call(key) == root ? count : 0 }
        end
        best, best_weight = weight.max_by { |root, w| [w, root] }
        others = weight.values.sum - best_weight
        best if best_weight >= DOMINANCE_MIN_OCCURRENCES && best_weight >= DOMINANCE_RATIO * others
      end

      def create_entities(groups)
        entity_for = {}
        groups.each do |items|
          mentions = items.flat_map { |i| i["mentions"].map { |m| [i["extraction"], m] } }.uniq { |ex, m| [ex.id, m["start"]] }
          next if mentions.empty?

          name = canonical_name(items)
          entity = @graph.entities.find_by(entity_type: items.first["type"], normalized_name: TextNormalizer.normalize(name)) ||
                   Entity.create!(graph_version: @graph, name: name, entity_type: items.first["type"],
                                  description: items.map { |i| i["description"] }.max_by(&:length))
          create_mentions(entity, mentions)
          create_aliases(entity, items, mentions)
          items.each { |i| entity_for[[i["extraction"].id, i["name"]]] = entity }
        end
        mark_ambiguous_aliases
        entity_for
      end

      # Nom le plus fréquent ; pour un personnage, la forme courte cède devant une forme complète bien
      # attestée (« Jorane Sutt » plutôt que « Sutt », « Hari Seldon » plutôt que « docteur Seldon »).
      def canonical_name(items)
        counts = items.map { |i| i["name"] }.tally
        return counts.max_by { |n, count| [count, n.length] }.first unless items.first["type"] == DOMINANCE_TYPE

        complete = counts.reject do |name, _|
          counts.any? { |other, n| n >= DOMINANCE_MIN_OCCURRENCES && tokens(name).to_set < tokens(other).to_set }
        end
        (complete.presence || counts).max_by { |n, count| [count, n.length] }.first
      end

      def create_mentions(entity, mentions)
        rows = mentions.map do |extraction, m|
          { graph_version_id: @graph.id, entity_id: entity.id, chunk_extraction_id: extraction.id,
            chunk_id: extraction.chunk_id, surface_text: m["surface"], start_char: m["start"], end_char: m["end"],
            created_at: Time.current, updated_at: Time.current }
        end
        EntityMention.insert_all(rows, unique_by: :index_entity_mentions_uniqueness)
      end

      def create_aliases(entity, items, mentions)
        counts = mentions.map { |_, m| TextNormalizer.normalize(m["surface"]) }.tally
        surfaces = items.flat_map { |i| i["aliases"] }.uniq
        surfaces.group_by { |s| TextNormalizer.normalize(s) }.each do |normalized, variants|
          next if normalized.empty?

          alias_row = entity.entity_aliases.find_or_initialize_by(graph_version: @graph, normalized_alias: normalized)
          alias_row.display_alias ||= variants.first
          alias_row.mention_count = counts.fetch(normalized, 0)
          alias_row.origin = normalized == entity.normalized_name ? "name" : "extracted"
          alias_row.save!
        end
      end

      def mark_ambiguous_aliases
        shared = @graph.entity_aliases.group(:normalized_alias).having("count(*) > 1").pluck(:normalized_alias)
        @graph.entity_aliases.where(normalized_alias: shared).update_all(is_ambiguous: true)
      end

      def create_relations(extractions, entity_for)
        found = Hash.new { |h, k| h[k] = [] }
        extractions.each do |extraction|
          extraction.result["relations"].each do |r|
            subject = entity_for[[extraction.id, r["subject"]]]
            object = entity_for[[extraction.id, r["object"]]]
            predicate = @predicates[r["predicate"]]
            next unless subject && object && predicate && subject != object

            subject, object = [subject, object].sort_by(&:id) if predicate.is_symmetric
            found[[subject, predicate, object]] << [extraction, r]
          end
        end
        found.each { |(subject, predicate, object), evidences| create_relation(subject, predicate, object, evidences) }
      end

      def create_relation(subject, predicate, object, evidences)
        best = evidences.map { |_, r| r["assertion_type"] }.max_by { |t| ASSERTION_RANK.fetch(t, 0) }
        relation = Relation.create!(
          graph_version: @graph, subject_entity: subject, predicate: predicate, object_entity: object,
          assertion_type: best, score_evidence_nature: NATURE_SCORE.fetch(best),
          score_evidence_quality: average(evidences.map { |_, r| r["quality_score"] }),
          score_corroboration: [25 * evidences.map { |ex, _| ex.chunk_id }.uniq.size, 100].min,
          score_extraction: average(evidences.map { |_, r| r["confidence"] })
        )
        evidences.uniq { |ex, r| [ex.chunk_id, r["quote"]["start"], r["quote"]["end"]] }.each do |extraction, r|
          RelationEvidence.create!(graph_version: @graph, relation: relation, chunk_extraction: extraction,
                                   chunk_id: extraction.chunk_id, quote: r["quote"]["text"],
                                   start_char: r["quote"]["start"], end_char: r["quote"]["end"],
                                   assertion_type: r["assertion_type"], quality_score: r["quality_score"],
                                   extraction_confidence: r["confidence"])
        end
      end

      def average(values) = (values.sum.to_f / values.size).round
    end
  end
end
