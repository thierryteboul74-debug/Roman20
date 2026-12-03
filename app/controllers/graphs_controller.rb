# Roman 2.0 : graphe des personnages et des lieux d'un livre. La page est dessinée par graph_controller.js, qui
# lit les données dans l'API JSON (api/v1/works/:id/graph) ; la fiche d'une entité vient d'EntitiesController.
class GraphsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/graph (?answer=ID : met en évidence une réponse du chat RAG, ID = message de l'assistant)
  def show
    explorer = Roman::GraphExplorer.new(@graph, user: current_user)
    @chapters = explorer.timeline[:chapters]
    @summary_ids = Roman::Rag::Retriever.chapter_summaries(@corpus).chapters.pluck(:position, :id).to_h
    @turn = find_turn
    @focus = explorer.subgraph(**@turn.graph_focus) if @turn
  end

  private

  def find_turn
    return if params[:answer].blank?

    message = Message.joins(:chat).merge(current_user.chats.rag.where(book: @book)).find(params[:answer])
    RagTurn.for(message.chat).find { |turn| turn.answer == message }
  end
end
