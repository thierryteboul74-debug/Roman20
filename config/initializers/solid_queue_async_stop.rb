# Solid Queue en mode async dans Puma (config/puma.rb) : Puma 8 arrête le
# superviseur depuis son trap SIGTERM. Dans ce contexte, Ruby interdit les
# mutex : les hooks d'arrêt (ActiveSupport::Notifications, ruby_llm) lèvent
# ThreadError et le superviseur reste inscrit en base, si bien qu'un job en
# cours lors d'un redémarrage Heroku finirait en échec au lieu d'être repris.
# L'arrêt s'exécute donc dans un thread ordinaire, que le trap attend.
module SolidQueueAsyncStopOutsideTrap
  def stop
    Thread.new { super }.join
  end
end

Rails.application.config.after_initialize do
  SolidQueue::AsyncSupervisor.prepend(SolidQueueAsyncStopOutsideTrap) if defined?(SolidQueue::AsyncSupervisor)
end
