require "test_helper"

# Explorer : ouvert aux lecteurs seulement quand le graphe actif du livre est finalisé.
class CorpusExplorationPolicyExploreTest < ActiveSupport::TestCase
  def book_with_graph(status)
    book = Book.new(title: "Livre")
    graph = status && GraphVersion.new(status: status)
    book.define_singleton_method(:active_graph_version) { graph }
    book
  end

  setup do
    @reader = User.new(admin: false)
    @admin = User.new(admin: true)
  end

  test "lecteur : graphe finalisé uniquement" do
    assert CorpusExplorationPolicy.new(@reader, book_with_graph("finalized")).explore?
    refute CorpusExplorationPolicy.new(@reader, book_with_graph("building")).explore?
    refute CorpusExplorationPolicy.new(@reader, book_with_graph(nil)).explore?
  end

  test "administrateur : aussi un graphe en cours de construction ; chapitres réservés (show?)" do
    assert CorpusExplorationPolicy.new(@admin, book_with_graph("building")).explore?
    assert CorpusExplorationPolicy.new(@admin, :corpus_exploration).show?
    refute CorpusExplorationPolicy.new(@reader, :corpus_exploration).show?
  end

  test "sans utilisateur : refusé" do
    refute CorpusExplorationPolicy.new(nil, book_with_graph("finalized")).explore?
  end
end
