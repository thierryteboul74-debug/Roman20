require "test_helper"

# K2 : concurrence RÉELLE entre écritures et finalisation (2 connexions PostgreSQL, 2 threads).
# Tests non transactionnels : les données doivent être validées pour être vues par l'autre connexion.
class Roman::GraphConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  teardown { purge_committed_roman_data! }

  def consolidating_graph
    graph = building_graph!(sealed_corpus!)
    @data = populate_graph!(graph)
    graph.start_consolidation!
    graph
  end

  # Ajoute une entité avec sa mention (requis pour que la finalisation reste possible).
  def add_entity_with_mention(graph, name)
    entity = Entity.create!(graph_version_id: graph.id, name: name, entity_type: "character")
    EntityMention.create!(graph_version_id: graph.id, entity: entity, chunk_extraction: @data[:extractions][2],
                          chunk: @data[:micros][2], surface_text: "Ils", start_char: 0, end_char: 3)
    entity
  end

  def in_thread(&block)
    Thread.new do
      Thread.current.report_on_exception = false
      ActiveRecord::Base.connection_pool.with_connection(&block)
    end
  end

  test "scénario A : la finalisation ATTEND l'écriture en cours, puis l'inclut" do
    graph = consolidating_graph
    inserted = Queue.new
    may_commit = Queue.new

    writer = in_thread do
      ActiveRecord::Base.transaction do
        add_entity_with_mention(graph, "Aouda") # le trigger pose FOR SHARE sur la version de graphe
        inserted << true
        may_commit.pop
      end
    end
    inserted.pop

    finalizer = in_thread { GraphVersion.find(graph.id).finalize! }
    sleep 0.7
    assert finalizer.alive?, "la finalisation aurait dû attendre la transaction d'écriture"
    assert_equal "consolidating", GraphVersion.find(graph.id).status

    may_commit << true
    writer.join
    finalizer.join

    graph.reload
    assert_equal "finalized", graph.status
    assert_includes graph.entities.pluck(:name), "Aouda"
  end

  test "scénario B : une écriture tardive échoue une fois la finalisation validée" do
    graph = consolidating_graph
    locked = Queue.new
    may_commit = Queue.new

    finalizer = in_thread do
      ActiveRecord::Base.transaction do
        g = GraphVersion.lock.find(graph.id)
        g.update!(status: "finalized")
        g.pipeline_run.succeed!
        locked << true
        may_commit.pop
      end
    end
    locked.pop

    writer = in_thread { add_entity_with_mention(graph, "Fix") }
    sleep 0.7
    assert writer.alive?, "l'écriture aurait dû attendre la finalisation (FOR SHARE vs FOR UPDATE)"

    may_commit << true
    finalizer.join
    error = assert_raises(ActiveRecord::StatementInvalid) { writer.join }
    assert_match(/est finalized : INSERT interdit sur entities/, error.message)
    assert_not_includes graph.reload.entities.pluck(:name), "Fix"
  end

  test "scénario C : deux finalisations simultanées, une seule effective, aucune erreur" do
    graph = consolidating_graph
    threads = 2.times.map { in_thread { GraphVersion.find(graph.id).finalize! } }
    threads.each(&:join)
    assert_equal "finalized", graph.reload.status
    assert_equal "succeeded", graph.pipeline_run.status
  end

  test "scellement du corpus : même protection (écriture tardive refusée)" do
    corpus = sealed_corpus!(seal: false)
    locked = Queue.new
    may_commit = Queue.new
    sealer = in_thread do
      ActiveRecord::Base.transaction do
        c = CorpusVersion.lock.find(corpus.id)
        c.seal!
        locked << true
        may_commit.pop
      end
    end
    locked.pop
    writer = in_thread do
      Chunk.create!(corpus_version_id: corpus.id, level: "macro", position: 7, content: "x", start_char: 0, end_char: 1)
    end
    sleep 0.5
    assert writer.alive?
    may_commit << true
    sealer.join
    error = assert_raises(ActiveRecord::StatementInvalid) { writer.join }
    assert_match(/est sealed : INSERT interdit sur chunks/, error.message)
  end
end
