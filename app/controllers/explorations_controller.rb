# Roman 2.0 : données du parcours personnel du lecteur sur le graphe actif.
# Alimente la carte et la frise sans affichage dans la barre latérale.
# Les gestes sont enregistrés par exploration_controller.js dans l'API JSON
# (api/v1/works/:id/exploration).

class ExplorationsController < ApplicationController
  include ActiveCorpus

  # GET /books/:book_id/exploration
  def show
    @map = Roman::ExplorationMap.new(current_user, @book, @graph).call
  end

  # DELETE /books/:book_id/exploration
  # Efface le parcours du lecteur sur ce livre, toutes versions
  # du graphe confondues. Les conversations restent intactes.
  def destroy
    ExplorationEvent.where(user: current_user, book: @book).delete_all
    redirect_to book_exploration_path(@book), status: :see_other
  end
end
