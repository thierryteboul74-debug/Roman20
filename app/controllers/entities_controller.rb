# Roman 2.0 : fiche d'une entité du graphe actif (turbo-frame à côté du graphe). Aucun appel IA.
class EntitiesController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/entities/:id (filtres facultatifs : types, min_confidence, limit)
  def show
    @details = Roman::GraphExplorer.new(@graph, user: current_user, params: params).entity(params[:id])
    @entity = @details[:entity]
    # Ses propres questions rouvrent leur conversation du chat du livre, si elle existe encore
    @chat_ids = reader_chat_ids(@details[:questions])
    @names = @details[:nodes].to_h { |node| [node[:id], node[:name]] }
    # Ouverture de la fiche : rôle et phrase tirés des résumés du livre (marque-page respecté)
    @portrait = Roman::EntityPortrait.new(@graph, @entity,
                                          reading_limit: Roman::Rag::Perspective.reading_limit_for(current_user, @book)).call
  end
end
