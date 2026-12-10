require "test_helper"

# K3 (structure.sql), configuration IA unique, intégrité des triggers, seeds idempotents.
class StructureAndConfigTest < ActiveSupport::TestCase
  STRUCTURE = Rails.root.join("db/structure.sql")

  test "K3 : structure.sql existe, schema.rb n'existe plus, SCHEMA_FORMAT n'est pas forcé" do
    assert File.exist?(STRUCTURE)
    assert_not File.exist?(Rails.root.join("db/schema.rb"))
    assert_nil ENV["SCHEMA_FORMAT"]
    assert_equal :sql, ActiveRecord.schema_format
  end

  test "K3 : le dump contient les extensions et french_unaccent, aucun schéma d'évaluation" do
    sql = File.read(STRUCTURE)
    assert_match(/CREATE EXTENSION IF NOT EXISTS vector/, sql)
    assert_match(/CREATE EXTENSION IF NOT EXISTS unaccent/, sql)
    assert_match(/CREATE TEXT SEARCH CONFIGURATION public\.french_unaccent/, sql)
    assert_no_match(/roman_eval/, sql)
    assert_no_match(/CREATE SCHEMA public/, sql)
    assert_equal 46, sql.scan("ENABLE ALWAYS TRIGGER").size # 23 tables protégées (WI-1a : +2 ; WI-1b : +3 ; branches : +1)
  end

  test "les 46 triggers d'immutabilité sont présents et en ENABLE ALWAYS ; une désactivation est détectée" do
    assert_empty Roman::Integrity.problems
    ActiveRecord::Base.connection.execute("ALTER TABLE entities DISABLE TRIGGER entities_guard")
    assert_includes Roman::Integrity.problems, "entities_guard : état D (attendu A = ENABLE ALWAYS)"
  end

  # Code existant de l'équipe, à migrer vers RomanAi lors de l'intégration du chatbot (dette technique).
  KNOWN_HARDCODED_MODELS = %w[app/jobs/chat_response_job.rb app/services/question_suggester.rb].freeze

  test "le chargement des fixtures (disable_referential_integrity) ne rétrograde plus les triggers" do
    ActiveRecord::Base.connection.disable_referential_integrity { }
    assert_empty Roman::Integrity.problems
  end

  test "truncate_tables (db:truncate_all, db:seed:replant) refuse les tables protégées hors environnement de test" do
    original_env = Rails.env
    Rails.env = "development"
    error = assert_raises(ActiveRecord::ActiveRecordError) { ActiveRecord::Base.connection.truncate_tables("entities") }
    assert_match(/TRUNCATE refusé sur des tables protégées \(entities\)/, error.message)
  ensure
    Rails.env = original_env
  end

  test "configuration IA unique : dimension conforme à la colonne, aucun modèle en dur ailleurs" do
    RomanAi.check_embedding_dimensions!
    offenders = Dir[Rails.root.join("app/**/*.rb")].reject { |f| KNOWN_HARDCODED_MODELS.any? { |k| f.end_with?(k) } }.select do |file|
      File.read(file).match?(/["'](gpt-|text-embedding-)/)
    end
    assert_empty offenders.map { |f| f.delete_prefix("#{Rails.root}/") }
  end

  test "recherche plein texte française sans accents" do
    corpus = sealed_corpus!
    assert_equal ["Passepartout entra au service de Fogg."], corpus.chunks.micro.matching_text("passepartout service").pluck(:content)
    assert_equal 1, corpus.chunks.micro.matching_text("habitait").count
  end

  test "recherche vectorielle neighbor sur les micro-chunks d'une version" do
    corpus = sealed_corpus!
    nearest = corpus.chunks.micro.nearest_neighbors(:embedding, vector_for(1), distance: "cosine").first
    assert_equal "Passepartout entra au service de Fogg.", nearest.content
  end

  PREDICATE_SEEDS = Rails.root.join("db/seeds/predicates.rb").to_s

  test "seeds idempotents : prédicats chargés une fois, désactivés (jamais supprimés) s'ils disparaissent" do
    2.times { load PREDICATE_SEEDS }
    assert_equal 10, Predicate.active.count
    Predicate.create!(code: "obsolete", label: "obsolète", category: "other")
    load PREDICATE_SEEDS
    assert_not Predicate.find_by(code: "obsolete").active
    assert_equal 10, Predicate.active.count
  end
end
