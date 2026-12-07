# Demande de suppression d'un livre du Catalogue, faite par un lecteur : POST /books/:book_id/deletion_requests
# L'administrateur la traite ensuite (page Maintenance) : il supprime le livre ou refuse la demande.
class DeletionRequestsController < ApplicationController
  before_action :set_book

  def create
    authorize @book, :request_deletion?

    # REASONS.key? -> refuse un motif vide ou inventé, avec « Choisis un motif dans la liste. »
    unless DeletionRequest::REASONS.key?(params[:reason])
      return back_with(alert: "Choisis un motif dans la liste.")
    end

    # user.deletion_requests.build -> la demande est au nom du lecteur connecté ; le modèle recopie le titre et l'auteur et refuse s'il y a déjà une demande en cours.
    deletion_request = current_user.deletion_requests.build(book: @book, reason: params[:reason])
    if deletion_request.save
      back_with(notice: "Ta demande de suppression a été envoyée à l'administrateur.")
    else
      back_with(alert: deletion_request.errors.full_messages.to_sentence)
    end

  # filet de sécurité si la base arrête une demande en double.
  rescue ActiveRecord::RecordNotUnique
    # Deux demandes au même instant : l'index unique de la base arrête la deuxième
    back_with(alert: "Une demande de suppression est déjà en cours pour ce livre.")
  end

  private

  # seul un livre que le lecteur peut voir (Book.visible_to) peut être visé.
  def set_book
    @book = Book.visible_to(current_user).find(params[:book_id])
  end

  # La méthode renvoie le lecteur sur la page d'où il vient, avec un message.
  def back_with(**flash_message)
    redirect_back fallback_location: book_path(@book), status: :see_other, **flash_message
  end
end
