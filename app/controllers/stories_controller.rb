# Roman 2.0 : « Le récit », dans la zone d'information de l'Explorer (turbo-frame entity_sheet) quand aucune fiche
# n'est ouverte. Suit la frise : synopsis pour le livre entier, résumé du chapitre cliqué, ou des chapitres choisis.
# Anti-spoiler : marque-page actif (bookmark=1), jamais de synopsis ni de chapitre au-delà du dernier chapitre lu.
# Aucun appel IA : résumés déjà produits par le pipeline.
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
    elsif from.nil? && to.nil?
      @synopsis = summaries.book.first
      # Onglets « Lieux » et « Repères de temps » du livre entier : ceux des résumés de chapitres, dans l'ordre
      @book_chapters = chapters.leaves.to_a
      @summaries = summaries.chapters.where(chapter_id: @book_chapters.map(&:id)).index_by(&:chapter_id)
      return
    end

    @chapters = chapters.where(position: (from || to)..(to || from)).to_a
    @summaries = summaries.chapters.where(chapter_id: @chapters.map(&:id)).index_by(&:chapter_id)
  end
end
