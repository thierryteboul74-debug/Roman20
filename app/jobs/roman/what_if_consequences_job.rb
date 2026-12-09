# Roman 2.0, What If : analyse des conséquences d'une divergence (Roman::WhatIf::Consequences), en arrière-plan.
# La page du scénario se recharge seule tant que l'analyse est en cours.
module Roman
  class WhatIfConsequencesJob < ApplicationJob
    queue_as :default

    def perform(chat_id)
      scenario = Roman::WhatIf::Scenario.new(Chat.find(chat_id))
      return unless scenario.pending?

      arc = Roman::WhatIf::Arc.new(scenario.book, user: scenario.chat.user)
      node = arc.find(scenario.event_key)
      return scenario.update!(status: "failed") unless node

      analysis = Roman::WhatIf::Consequences.call(arc: arc, node: node, divergence: scenario.divergence, chat: scenario.chat)
      scenario.update!(status: "ready", analysis: analysis)
    rescue StandardError => e
      Rails.logger.warn("[Roman::WhatIfConsequencesJob] chat ##{chat_id} : #{e.class}: #{e.message}")
      scenario&.update!(status: "failed")
    end
  end
end
