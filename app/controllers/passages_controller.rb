# Roman 2.0 : texte intégral d'un passage du livre, affiché dans le tiroir des sources (turbo-frame).
# Réservé aux administrateurs (CorpusExplorationPolicy).
class PassagesController < ApplicationController
  before_action -> { authorize :corpus_exploration, :show? }

  # GET /books/:book_id/passages/:id (?evidence=ID : surligne la citation qui prouve un fait du graphe)
  def show
    @book = Book.find(params[:book_id])
    # Toutes les versions de corpus du livre : une ancienne réponse garde ses sources après un retraitement
    @passage = Chunk.where(corpus_version: @book.corpus_versions).includes(:chapter, :parent).find(params[:id])
    @quote = RelationEvidence.find_by(id: params[:evidence], chunk_id: @passage.id)&.quote if params[:evidence]
  end
end
