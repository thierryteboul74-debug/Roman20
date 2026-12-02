require "test_helper"

# K1 (gel des graphes finalisés), P1 (candidate / active / archived), P3 (aucune suppression).
class Roman::GraphImmutabilityTest < ActiveSupport::TestCase
  GRAPH_TABLES = %w[chunk_extractions entities entity_aliases entity_mentions relations relation_evidences].freeze

  test "un graphe ne peut être construit que sur un corpus scellé" do
    corpus = sealed_corpus!(seal: false)
    assert_db_rejects(/corpus scellé/) { building_graph!(corpus) }
  end

  test "finalisation : contrôles de complétude exécutés par PostgreSQL" do
    graph = building_graph!(sealed_corpus!)
    data = populate_graph!(graph)
    graph.start_consolidation!
    data[:extractions].last.update!(status: "pending")
    assert_db_rejects(/couverture 2\/3/) { graph.finalize! }
    data[:extractions].last.update!(status: "succeeded")
    Relation.create!(graph_version: graph, subject_entity: data[:fogg], predicate: predicate!("rencontre"),
                     object_entity: data[:passepartout], assertion_type: "inferred", score_evidence_nature: 50,
                     score_evidence_quality: 50, score_corroboration: 20, score_extraction: 50)
    assert_db_rejects(/relation sans preuve/) { graph.finalize! }
  end

  test "K1 : toute écriture dans un graphe finalisé est refusée, par toutes les voies" do
    graph, data = finalized_graph!
    GRAPH_TABLES.each do |table|
      model = table.classify.constantize
      assert_db_rejects(/est finalized : UPDATE interdit sur #{table}/) { model.where(graph_version_id: graph.id).update_all(updated_at: Time.current) }
      assert_db_rejects(/est finalized : DELETE interdit sur #{table}/) { model.where(graph_version_id: graph.id).delete_all }
      assert_db_rejects(/TRUNCATE interdit sur #{table}/) { ActiveRecord::Base.connection.execute("TRUNCATE #{table} CASCADE") }
    end
    assert_db_rejects(/est finalized : INSERT interdit sur entities/) do
      Entity.insert_all([{ graph_version_id: graph.id, name: "Aouda", normalized_name: "aouda", entity_type: "character",
                           created_at: Time.current, updated_at: Time.current }])
    end
    assert_db_rejects(/est finalized : UPDATE interdit sur relations/) do
      ActiveRecord::Base.connection.execute("UPDATE relations SET score_extraction = 1 WHERE id = #{data[:relation].id}")
    end
    assert_raises(ActiveRecord::ReadOnlyRecord) { data[:fogg].update!(description: "x") }
    assert_raises(ActiveRecord::ReadOnlyRecord) { data[:relation].destroy! }
  end

  test "K1 : impossible de déplacer une ligne hors d'un graphe finalisé ou vers lui" do
    frozen, data = finalized_graph!
    open_graph = building_graph!(sealed_corpus!(frozen.book))
    fresh = Entity.create!(graph_version: open_graph, name: "Aouda", entity_type: "character")
    assert_db_rejects(/graph_version_id est immuable/) { Entity.where(id: data[:fogg].id).update_all(graph_version_id: open_graph.id) }
    assert_db_rejects(/graph_version_id est immuable/) { Entity.where(id: fresh.id).update_all(graph_version_id: frozen.id) }
  end

  test "K1 : la version finalisée elle-même ne change plus, sauf son activation" do
    graph, = finalized_graph!
    assert_db_rejects(/seules l'activation et la désactivation/) { GraphVersion.where(id: graph.id).update_all(status: "building") }
    assert_db_rejects(/seules l'activation et la désactivation/) { GraphVersion.where(id: graph.id).update_all(prompt_version: "v2") }
    assert_db_rejects(/suppression de graph_version .* interdite \(P3\)/) { GraphVersion.where(id: graph.id).delete_all }
  end

  test "P1 : candidat -> actif -> archivé -> actif ; un seul actif par livre ; candidat jamais archivé directement" do
    first, = finalized_graph!
    second_graph = building_graph!(sealed_corpus!(first.book))
    populate_graph!(second_graph)
    second_graph.start_consolidation!
    second_graph.finalize!

    assert_equal %w[candidate candidate], [first, second_graph].map { |g| g.reload.activation_state }
    assert_db_rejects(/activation candidate -> archived interdite/) do
      GraphVersion.where(id: first.id).update_all(activation_state: "archived", activated_at: Time.current, deactivated_at: Time.current)
    end
    first.activate!
    assert_equal first, first.book.reload.active_graph_version
    second_graph.activate!
    assert_equal "archived", first.reload.activation_state
    assert_equal "active", second_graph.reload.activation_state
    assert_db_rejects(/index_graph_versions_one_active_per_book/) { GraphVersion.where(id: first.id).update_all(activation_state: "active") }
    first.activate!
    assert_equal "archived", second_graph.reload.activation_state
    assert_equal [first.id], GraphVersion.active.where(book_id: first.book_id).pluck(:id)
  end

  test "P1 : un graphe non finalisé ne peut pas être activé" do
    graph = building_graph!(sealed_corpus!)
    assert_db_rejects(/graph_versions_only_finalized_can_be_activated/) do
      graph.update_columns(activation_state: "active", activated_at: Time.current)
    end
  end

  test "K5 graphe : transitions interdites et états finaux" do
    graph = building_graph!(sealed_corpus!)
    assert_db_rejects(/transition building -> finalized interdite/) { graph.update_columns(status: "finalized", finalized_at: Time.current) }
    graph.fail!("extraction impossible")
    assert_equal "failed", graph.pipeline_run.reload.status
    assert_db_rejects(/est failed \(état final\)/) { GraphVersion.where(id: graph.id).update_all(status: "building") }
    assert_db_rejects(/est failed : INSERT interdit sur entities/) do
      Entity.create!(graph_version_id: graph.id, name: "X", entity_type: "other")
    end
  end

  test "pendant la construction, la consolidation peut fusionner et supprimer" do
    graph = building_graph!(sealed_corpus!)
    data = populate_graph!(graph)
    graph.start_consolidation!
    duplicate = Entity.create!(graph_version: graph, name: "Mr Fogg", entity_type: "character")
    assert duplicate.destroy
    assert data[:relation].update!(score_corroboration: 100)
    assert_equal BigDecimal("89.0"), data[:relation].reload.confidence_score
  end
end
