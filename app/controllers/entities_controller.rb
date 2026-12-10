# Roman 2.0 : fiche d'une entité du graphe actif (turbo-frame sous la carte de l'Explorer). Aucun appel IA : la
# présentation d'un personnage a été rédigée par le pipeline narratif (CharacterProfile).
class EntitiesController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/entities/:id (filtres facultatifs : types, min_confidence, limit ; bookmark=1 : marque-page)
  def show
    @details = Roman::GraphExplorer.new(@graph, user: current_user, params: params).entity(params[:id])
    @entity = @details[:entity]
    # Ses propres questions rouvrent leur conversation du chat du livre, si elle existe encore
    @chat_ids = reader_chat_ids(@details[:questions])
    @names = @details[:nodes].to_h { |node| [node[:id], node[:name]] } # partenaire cité par les questions proposées
    # Qui est ce personnage : sa fiche, sauf si elle dévoile des chapitres au-delà du marque-page actif
    if @entity[:type] == "character"
      reading_limit = Roman::Rag::Perspective.reading_limit_for(current_user, @book) if params[:bookmark] == "1"
      profile = CharacterProfile.active_for(@graph, @entity[:id])
      @profile = profile if profile&.readable_until?(reading_limit)
      @profile_beyond_bookmark = profile.present? && @profile.nil? # masquée par le marque-page : on le dit
    end
  end
end
