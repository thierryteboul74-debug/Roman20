# Maintenance (administrateur) : liste des demandes de suppression de livres en attente. GET /maintenance
class MaintenanceController < ApplicationController
  def index
    authorize DeletionRequest, :index?
    # Les plus anciennes d'abord : ce sont les premières à traiter
    @requests = DeletionRequest.pending.where.not(book_id: nil).includes(:user).order(:created_at)
  end
end
