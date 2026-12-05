# Roman 2.0 : fait du graphe de connaissances et citations qui le prouvent, dans le tiroir des sources (turbo-frame).
# Réservé aux administrateurs (CorpusExplorationPolicy).
class FactsController < ApplicationController
  before_action -> { authorize :corpus_exploration, :show? }

  # GET /books/:book_id/facts/:id
  def show
    @book = Book.find(params[:book_id])
    # Toutes les versions du graphe : une ancienne réponse garde ses sources après un retraitement
    @fact = Relation.where(graph_version: @book.graph_versions)
                    .includes(:subject_entity, :object_entity, :predicate, relation_evidences: { chunk: :chapter })
                    .find(params[:id])
  end
end
