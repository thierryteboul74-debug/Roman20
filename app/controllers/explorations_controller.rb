# Roman 2.0 : « Mon exploration », carte personnelle du lecteur sur le graphe actif (turbo-frame à côté du graphe).
# Les gestes sont enregistrés par exploration_controller.js dans l'API JSON (api/v1/works/:id/exploration).
class ExplorationsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/exploration
  def show
    @map = Roman::ExplorationMap.new(current_user, @book, @graph).call
    @questions = @map[:questions].uniq { |question| question[:question] }.first(8)
    @rag_chat_ids = current_user.chats.rag.where(id: @questions.pluck(:chat_id)).ids
  end
end
