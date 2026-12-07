# Roman 2.0 : résumé détaillé (synopsis, chapitre ou épisode), affiché dans le tiroir des sources (turbo-frame).
# Explorer : ouvert aux lecteurs si le graphe actif du livre est finalisé (CorpusExplorationPolicy#explore?).
class SummariesController < ApplicationController

  # GET /books/:book_id/summaries/:id
  def show
    @book = Book.visible_to(current_user).find(params[:book_id])
    authorize @book, :explore?, policy_class: CorpusExplorationPolicy
    # Toutes les versions de corpus du livre : une ancienne réponse garde ses sources après un retraitement
    @summary = CorpusSummary.where(corpus_version: @book.corpus_versions)
                            .includes(:chapter, chunk: :chapter).find(params[:id])
  end
end
