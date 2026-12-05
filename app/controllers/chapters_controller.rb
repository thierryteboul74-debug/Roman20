# Roman 2.0 : synopsis du livre, puis chapitres dans l'ordre avec leur résumé et leurs épisodes. Aucun appel IA.
class ChaptersController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/chapters
  def index
    summaries = Roman::Rag::Retriever.chapter_summaries(@corpus)
    @synopsis = summaries.book.first
    @chapters = @corpus.chapters.order(:position)
    @summaries = summaries.chapters.index_by(&:chapter_id)
    @episodes = Roman::Rag::Retriever.macro_summaries(@corpus).includes(:chunk)
                                     .sort_by { |episode| episode.chunk.start_char }
                                     .group_by { |episode| episode.chunk.chapter_id }
  end
end
