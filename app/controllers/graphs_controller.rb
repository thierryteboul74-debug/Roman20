# Roman 2.0 : graphe des personnages et des lieux d'un livre. La page est dessinée par graph_controller.js, qui
# lit les données dans l'API JSON (api/v1/works/:id/graph) ; la fiche d'une entité vient d'EntitiesController.
class GraphsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/graph
  def show
    @chapters = Roman::GraphExplorer.new(@graph, user: current_user).timeline[:chapters]
    @summary_ids = Roman::Rag::Retriever.chapter_summaries(@corpus).chapters.pluck(:position, :id).to_h
  end
end
