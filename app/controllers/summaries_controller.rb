# Roman 2.0 : résumé détaillé (synopsis, chapitre ou épisode), affiché dans le tiroir des sources (turbo-frame).
# Réservé aux administrateurs (CorpusExplorationPolicy).
class SummariesController < ApplicationController
  before_action -> { authorize :corpus_exploration, :show? }

  # GET /books/:book_id/summaries/:id
  def show
    @book = Book.find(params[:book_id])
    # Toutes les versions de corpus du livre : une ancienne réponse garde ses sources après un retraitement
    @summary = CorpusSummary.where(corpus_version: @book.corpus_versions)
                            .includes(:chapter, chunk: :chapter).find(params[:id])
  end
end
