# Appels IA du pipeline en parallèle (résumés, fiches personnages) : `concurrency` threads, chacun avec sa
# connexion à la base. La première erreur arrête les autres workers (ils ne prennent plus de nouvel élément),
# puis elle remonte. Les résultats sont rendus dans l'ordre d'achèvement : à l'appelant de les trier.
module Roman
  module Parallel
    module_function

    def map(items, concurrency:, &block)
      queue = Queue.new
      items.each { |item| queue << item }
      results = []
      errors = []
      mutex = Mutex.new
      workers = Array.new([concurrency.to_i, items.size].min) do
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            while errors.empty? && (item = next_item(queue))
              result = block.call(item)
              mutex.synchronize { results << result }
            end
          rescue StandardError => e
            mutex.synchronize { errors << e }
          end
        end
      end
      workers.each(&:join)
      raise errors.first if errors.any?

      results
    end

    def next_item(queue)
      queue.pop(true)
    rescue ThreadError
      nil
    end
  end
end
