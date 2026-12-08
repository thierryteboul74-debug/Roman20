# Roman 2.0 : « Le récit », dans la zone d'information de l'Explorer (turbo-frame story_sheet) quand aucune fiche
# n'est ouverte. Suit la frise : synopsis pour le livre entier, résumé du chapitre cliqué, ou des chapitres choisis.
# Anti-spoiler : marque-page actif (bookmark=1), jamais de synopsis ni de chapitre au-delà du dernier chapitre lu.
# Aucun appel IA : résumés déjà produits par le pipeline.
# Affiché dans la fenêtre « Résumé de l'histoire » de l'Explorer (story_modal_controller.js).
class StoriesController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/story?from=&to=&bookmark=1
  def show
    summaries = Roman::Rag::Retriever.chapter_summaries(@corpus)
    chapters = @corpus.chapters.where.not(title: Chapter::PREAMBLE_TITLE).order(:position)
    @bookmark = params[:bookmark] == "1"
    @reading_limit = Roman::Rag::Perspective.reading_limit_for(current_user, @book) if @bookmark
    from, to = params[:from].presence&.to_i, params[:to].presence&.to_i

    if @bookmark
      return render(:choose_bookmark) unless @reading_limit

      readable = chapters.leaves
      to = [to || @reading_limit, @reading_limit].min
      from = [from || readable.first&.position.to_i, to].min
      chapters = readable
    end
    # Liste des chapitres proposée dans la fenêtre « Résumé de l'histoire » ; marque-page actif : jusqu'au dernier lu
    @options = (@bookmark ? chapters.where(position: ..@reading_limit) : chapters).to_a
    if !@bookmark && from.nil? && to.nil?
      @synopsis = summaries.book.first
      return
    end

    @chapters = chapters.where(position: (from || to)..(to || from)).to_a
    @summaries = summaries.chapters.where(chapter_id: @chapters.map(&:id)).index_by(&:chapter_id)
  end
end
