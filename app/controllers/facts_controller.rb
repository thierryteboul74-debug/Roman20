# Roman 2.0 : fait du graphe de connaissances et citations qui le prouvent, dans le tiroir des sources (turbo-frame).
# Explorer : ouvert aux lecteurs si le graphe actif du livre est finalisé (CorpusExplorationPolicy#explore?).
class FactsController < ApplicationController

  # GET /books/:book_id/facts/:id
  def show
    @book = Book.visible_to(current_user).find(params[:book_id])
    authorize @book, :explore?, policy_class: CorpusExplorationPolicy
    # Toutes les versions du graphe : une ancienne réponse garde ses sources après un retraitement
    @fact = Relation.where(graph_version: @book.graph_versions)
                    .includes(:subject_entity, :object_entity, :predicate, relation_evidences: { chunk: :chapter })
                    .find(params[:id])
  end
end
