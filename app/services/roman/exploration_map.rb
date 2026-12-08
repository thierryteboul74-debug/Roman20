# Carte du lecteur (étape 5.3) : synthèse de son journal d'exploration sur le graphe ACTIF d'un livre.
# Lecture seule, aucun appel IA. Strictement personnelle (un utilisateur, un livre).
#
#  visited    entités ouvertes ou développées (fiche), et entités mobilisées par ses questions
#  traversed  liens parcourus : lien ouvert, fait utilisé par une réponse, ou deux fiches ouvertes à la suite
#             et reliées dans le graphe (le lecteur a « suivi » ce lien)
#  frontier   voisins directs des entités visitées, pas encore ouverts : « à découvrir »
#  trail      fil d'Ariane : les dernières fiches ouvertes, dans l'ordre
#  chapters   couverture par chapitre : part des entités du chapitre déjà visitées, chapitres regardés
#  questions  questions posées (réponse conservée : la rouvrir ne coûte rien)
#  talked     personnages à qui le lecteur a déjà parlé : ceux d'une conversation (mode « discussion »)
#             où ils répondent et où il a posé au moins une question (bulle de chat sur la carte)
module Roman
  class ExplorationMap
    TRAIL_LENGTH = 30
    FRONTIER_LIMIT = 40
    QUESTIONS_LIMIT = 50
    EXPLORED_COVERAGE = 0.25 # un chapitre est « exploré » à partir de 25 % de ses entités visitées (ou s'il a été lu)
    OPEN_KINDS = %w[entity_opened entity_expanded].freeze

    def initialize(user, book, graph)
      @user = user
      @book = book
      @graph = graph
    end

    def call
      {
        graph_id: @graph.id, events: events.size,
        visited: visited.map { |id, v| node(id).merge(count: v[:count], opened: v[:opened], questions: v[:questions]) },
        traversed: traversed_json, frontier: frontier.map { |id| node(id) },
        trail: trail, chapters: chapters, questions: questions, stats: stats,
        talked: talked
      }
    end

    private

    # Identifiants des personnages à qui le lecteur a déjà parlé
    def talked
      personas = Chat.where(user: @user, book: @book, mode: "discussion")
                     .where(id: Message.where(role: "user").select(:chat_id))
                     .pluck(:setup).map { |setup| setup.to_h["persona"].to_h }
                     .select { |persona| persona["kind"] == "character" }
      return [] if personas.empty?

      characters = @graph.entities.where(entity_type: "character")
      characters.where(id: personas.filter_map { |p| p["entity_id"] })
                .or(characters.where(normalized_name: personas.filter_map { |p| p["entity_key"].presence }))
                .pluck(:id).uniq
    end

    # Nom, type et mentions : l'interface peut ajouter au graphe affiché les entités de la carte.
    def node(id)
      entity = nodes_by_id[id]
      { id: id, name: entity&.name, type: entity&.entity_type, mentions: mention_counts[id].to_i }
    end

    def nodes_by_id
      @nodes_by_id ||= @graph.entities.where(id: visited.keys + frontier).index_by(&:id)
    end

    def mention_counts
      @mention_counts ||= EntityMention.where(graph_version_id: @graph.id, entity_id: visited.keys + frontier)
                                       .group(:entity_id).count
    end

    # Liens parcourus, avec de quoi les dessiner (mêmes champs que l'API du graphe).
    def traversed_json
      relations = @graph.relations.where(id: traversed.keys).includes(:predicate).index_by(&:id)
      traversed.filter_map do |id, count|
        r = relations[id] or next
        { id: id, count: count, source: r.subject_entity_id, target: r.object_entity_id, predicate: r.predicate.code,
          label: r.predicate.label, confidence: r.confidence_score.to_f.round(1), assertion: r.assertion_type,
          evidences: r.score_corroboration.to_i }
      end
    end

    def events
      @events ||= ExplorationEvent.where(user: @user, book: @book).order(:id).to_a
    end

    # Identifiant sur le graphe actif d'une entité citée par un geste (report par clé stable si besoin).
    def entity_on_graph(event)
      return event.entity_id if event.graph_version_id == @graph.id

      remap[event.stable_key]
    end

    def remap
      @remap ||= begin
        keys = events.reject { |e| e.graph_version_id == @graph.id }.filter_map(&:stable_key).uniq
        key_sql = Arel.sql("entities.entity_type || ':' || entities.normalized_name")
        keys.empty? ? {} : @graph.entities.where("#{key_sql} IN (?)", keys).pluck(key_sql, :id).to_h
      end
    end

    def current_questions = events.select { |e| e.kind == "question_asked" && e.graph_version_id == @graph.id }

    def visited
      @visited ||= begin
        map = Hash.new { |h, k| h[k] = { count: 0, opened: false, questions: 0 } }
        events.each do |event|
          next unless OPEN_KINDS.include?(event.kind) && (id = entity_on_graph(event))

          map[id][:count] += 1
          map[id][:opened] = true
        end
        current_questions.each do |event|
          Array(event.payload["entity_ids"]).each do |id|
            map[id.to_i][:count] += 1
            map[id.to_i][:questions] += 1
          end
        end
        valid = @graph.entities.where(id: map.keys).pluck(:id).to_set
        map.select { |id, _| valid.include?(id) }
      end
    end

    def traversed
      @traversed ||= begin
        counts = Hash.new(0)
        events.each { |e| counts[e.relation_id] += 1 if e.kind == "relation_opened" && e.graph_version_id == @graph.id }
        current_questions.each { |e| Array(e.payload["relation_ids"]).each { |id| counts[id.to_i] += 1 } }
        followed_relations.each { |id| counts[id] += 1 }
        valid = @graph.relations.where(id: counts.keys).pluck(:id).to_set
        counts.select { |id, _| valid.include?(id) }
      end
    end

    # Deux fiches ouvertes à la suite et reliées : le lecteur a suivi le lien le plus sûr entre elles.
    def followed_relations
      pairs = opened_sequence.each_cons(2).reject { |a, b| a == b }.map(&:sort).uniq
      return [] if pairs.empty?

      ids = pairs.flatten.uniq
      by_pair = @graph.relations.where(subject_entity_id: ids, object_entity_id: ids).order(confidence_score: :desc)
                      .pluck(:id, :subject_entity_id, :object_entity_id)
                      .group_by { |_, s, o| [s, o].sort }
      pairs.filter_map { |pair| by_pair[pair]&.first&.first }
    end

    def opened_sequence
      @opened_sequence ||= events.select { |e| OPEN_KINDS.include?(e.kind) }.filter_map { |e| entity_on_graph(e) }
    end

    def frontier
      @frontier ||= compute_frontier
    end

    def compute_frontier
      seen = visited.keys
      return [] if seen.empty?

      relations = @graph.relations.where(subject_entity_id: seen).or(@graph.relations.where(object_entity_id: seen))
                        .order(confidence_score: :desc).limit(400).pluck(:subject_entity_id, :object_entity_id)
      seen_set = seen.to_set
      relations.flat_map { |s, o| [s, o] }.reject { |id| seen_set.include?(id) }.uniq.first(FRONTIER_LIMIT)
    end

    def trail
      steps = opened_sequence.chunk_while { |a, b| a == b }.map(&:first).last(TRAIL_LENGTH)
      names = @graph.entities.where(id: steps.uniq).pluck(:id, :name).to_h
      steps.filter_map.with_index { |id, i| names[id] && { step: i + 1, id: id, name: names[id] } }
    end

    def chapters
      @chapters ||= begin
        pairs = EntityMention.joins(:chunk).where(graph_version_id: @graph.id).distinct
                             .pluck("chunks.chapter_id", :entity_id).group_by(&:first)
        seen = visited.keys.to_set
        viewed = viewed_positions
        @graph.corpus_version.chapters.order(:position).map do |c|
          entities = Array(pairs[c.id]).map(&:last)
          explored = entities.count { |id| seen.include?(id) }
          { position: c.position, title: c.title, preamble: c.preamble?, part: c.part?, entities: entities.size,
            explored: explored, coverage: entities.empty? ? 0 : (explored.to_f / entities.size).round(3),
            viewed: viewed[c.position].to_i }
        end
      end
    end

    # Chapitres regardés sur la frise (un chapitre, une plage, ou du début au marque-page) ou lus
    # (passage ouvert dans ce chapitre).
    def viewed_positions
      counts = Hash.new(0)
      positions = @graph.corpus_version.chapters.leaves.where.not(title: Chapter::PREAMBLE_TITLE).pluck(:position)
      events.select { |e| e.kind == "chapters_viewed" }.each do |e|
        from = e.chapter_from || positions.min.to_i
        to = e.chapter_to || positions.max.to_i
        positions.each { |p| counts[p] += 1 if p.between?(from, to) }
      end
      chunk_ids = events.select { |e| e.kind == "passage_opened" && e.graph_version_id == @graph.id }.map(&:chunk_id)
      Chunk.joins(:chapter).where(id: chunk_ids).pluck("chapters.position").each { |p| counts[p] += 1 } if chunk_ids.any?
      counts
    end

    def questions
      current = current_questions.last(QUESTIONS_LIMIT).reverse
      live = Message.where(id: current.map(&:message_id)).pluck(:id).to_set
      current.map do |e|
        { id: e.id, message_id: e.message_id, chat_id: e.chat_id, question: e.payload["question"], at: e.created_at,
          cached: e.payload["cached"] == true, available: live.include?(e.message_id),
          entity_ids: Array(e.payload["entity_ids"]), relation_ids: Array(e.payload["relation_ids"]) }
      end
    end

    def stats
      characters = @graph.entities.where(entity_type: "character").pluck(:id)
      readable = chapters.reject { |c| c[:preamble] || c[:part] }
      { characters_total: characters.size, characters_visited: (characters & visited.keys).size,
        entities_total: @graph.entities.count, entities_visited: visited.size,
        relations_total: @graph.relations.count, relations_traversed: traversed.size,
        chapters_total: readable.size,
        chapters_touched: readable.count { |c| c[:coverage] >= EXPLORED_COVERAGE || c[:viewed].positive? },
        questions: current_questions.size }
    end
  end
end
