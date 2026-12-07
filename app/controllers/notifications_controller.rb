# Notifications du lecteur : livre supprimé du Catalogue, demande de suppression refusée. GET /notifications
class NotificationsController < ApplicationController
  def index
    @notifications = current_user.notifications.newest_first.limit(100).to_a
    # Ce qui était nouveau à l'arrivée sur la page : on les met en avant, puis tout est marqué comme lu
    @unread_ids = @notifications.select { |notification| notification.read_at.nil? }.map(&:id)
    Notification.mark_all_read!(current_user)
  end
end
