# Demandes de suppression d'un livre du Catalogue.
#   Lecteur : create  (POST /books/:book_id/deletion_requests)
#   Administrateur, depuis la page Maintenance : show, approve (supprimer le livre), refuse
class DeletionRequestsController < ApplicationController
  before_action :set_book, only: :create
  before_action :set_deletion_request, only: %i[show approve refuse]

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

  # GET /deletion_requests/:id : haut de la fiche du livre + ce que la suppression va effacer (admin)
  def show
    authorize @deletion_request, :show?
    return already_processed unless open_request?
    @book = @deletion_request.book
    @purge = Roman::BookPurge.new(@book)
    @inventory = @purge.inventory
  end
  # POST /deletion_requests/:id/approve : supprime le livre (le titre doit être retapé), prévient les lecteurs
  def approve
    authorize @deletion_request, :approve?
    return already_processed unless open_request?
    book = @deletion_request.book
    unless params[:confirmation_title].to_s.squish == book.title.to_s.squish
      return redirect_to deletion_request_path(@deletion_request),
                         alert: "Le titre saisi ne correspond pas : le livre n'a pas été supprimé.",
                         status: :see_other
    end
    BookDeletion.call(book, admin: current_user)
    redirect_to maintenance_path, status: :see_other,
                notice: "« #{@deletion_request.book_title} » a été supprimé définitivement. Les lecteurs concernés ont été prévenus."
  rescue Roman::BookPurge::Refused => e
    redirect_to deletion_request_path(@deletion_request), alert: e.message, status: :see_other
  end
  # POST /deletion_requests/:id/refuse : le livre reste au Catalogue, le lecteur qui avait demandé est prévenu
  def refuse
    authorize @deletion_request, :refuse?
    return already_processed unless open_request?
    DeletionRequest.transaction do
      @deletion_request.refuse!(current_user)
      Notification.create!(user: @deletion_request.user, kind: "request_refused",
                           book_title: @deletion_request.book_title, book_author: @deletion_request.book_author)
    end
    redirect_to maintenance_path, status: :see_other,
                notice: "La demande a été refusée. Le lecteur a été prévenu."
  end

  private
  
  def set_deletion_request
    @deletion_request = DeletionRequest.find(params[:id])
  end
  # Une demande se traite tant qu'elle est en attente et que son livre existe
  def open_request?
    @deletion_request.pending? && @deletion_request.book.present?
  end
  def already_processed
    redirect_to maintenance_path, notice: "Cette demande a déjà été traitée.", status: :see_other
  end

  # seul un livre que le lecteur peut voir (Book.visible_to) peut être visé.
  def set_book
    @book = Book.visible_to(current_user).find(params[:book_id])
  end

  # La méthode renvoie le lecteur sur la page d'où il vient, avec un message.
  def back_with(**flash_message)
    redirect_back fallback_location: book_path(@book), status: :see_other, **flash_message
  end
end
