# Roman 2.0 : fiche d'une entité du graphe actif (turbo-frame à côté du graphe). Aucun appel IA.
class EntitiesController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/entities/:id (filtres facultatifs : types, min_confidence, limit)
  def show
    @details = Roman::GraphExplorer.new(@graph, user: current_user, params: params).entity(params[:id])
    @entity = @details[:entity]
    # Ses propres questions rouvrent leur conversation, si elle existe dans le chat RAG
    @rag_chat_ids = current_user.chats.rag.where(id: @details[:questions].pluck(:chat_id)).ids
    @names = @details[:nodes].to_h { |node| [node[:id], node[:name]] }
  end
end
