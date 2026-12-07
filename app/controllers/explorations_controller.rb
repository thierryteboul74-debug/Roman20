# Roman 2.0 : « Mon exploration », carte personnelle du lecteur sur le graphe actif (turbo-frame à côté du graphe).
# Les gestes sont enregistrés par exploration_controller.js dans l'API JSON (api/v1/works/:id/exploration).
class ExplorationsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/exploration
  def show
    @map = Roman::ExplorationMap.new(current_user, @book, @graph).call
    @questions = @map[:questions].uniq { |question| question[:question] }
    @chat_ids = reader_chat_ids(@questions)
  end

  # DELETE /books/:book_id/exploration : efface le parcours du lecteur sur ce livre (tous ses gestes, toutes versions
  # du graphe confondues). Les conversations du Chat ne sont pas touchées. Le journal interdit seulement la
  # modification : la suppression est permise (ExplorationEvent#readonly? impose delete_all).
  def destroy
    ExplorationEvent.where(user: current_user, book: @book).delete_all
    redirect_to book_exploration_path(@book), status: :see_other
  end
end
