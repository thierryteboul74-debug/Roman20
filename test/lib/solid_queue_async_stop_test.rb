require "test_helper"

# config/initializers/solid_queue_async_stop.rb : en mode async dans Puma, le
# superviseur est arrêté depuis le trap SIGTERM, où Ruby interdit les mutex.
class SolidQueueAsyncStopTest < ActiveSupport::TestCase
  test "le superviseur async s'arrête hors du trap" do
    assert_includes SolidQueue::AsyncSupervisor.ancestors, SolidQueueAsyncStopOutsideTrap
  end

  test "un arrêt demandé depuis un trap de signal peut prendre un mutex" do
    supervisor_class = Class.new do
      attr_reader :error

      def stop
        Mutex.new.synchronize { :ok }
      rescue ThreadError => e
        @error = e
      end
      prepend SolidQueueAsyncStopOutsideTrap
    end
    supervisor = supervisor_class.new

    previous = Signal.trap("USR2") { supervisor.stop }
    Process.kill("USR2", Process.pid)
    sleep 0.2

    assert_nil supervisor.error
  ensure
    Signal.trap("USR2", previous || "DEFAULT")
  end
end
