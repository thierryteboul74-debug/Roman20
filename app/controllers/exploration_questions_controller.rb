# Roman 2.0 : « Mes questions » (sous-menu « Explorer ») — retirer une question de son journal d'exploration.
# Toutes les fois où le lecteur a posé la même question sur ce livre sont retirées (la liste les regroupe).
# La conversation du Chat, elle, est conservée : on la supprime depuis l'historique du Chat.
# Le journal est en insertion seule pour les mises à jour ; la base autorise la suppression de ses lignes.
class ExplorationQuestionsController < ApplicationController
  include ActiveCorpus

  # DELETE /books/:book_id/exploration/questions/:id (id : un geste « question_asked » du lecteur)
  def destroy
    journal = ExplorationEvent.where(user: current_user, book: @book, kind: "question_asked")
    # Déjà retirée (autre onglet) : résultat atteint, on réaffiche la liste
    if (event = journal.find_by(id: params[:id]))
      journal.where("payload->>'question' = ?", event.payload["question"]).delete_all
    end
    redirect_to book_exploration_path(@book), status: :see_other
  end
end
