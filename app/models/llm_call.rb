# Un appel API du pipeline avec sa sortie brute. in_flight -> succeeded | failed, puis figé.
class LlmCall < ApplicationRecord
  PURPOSES = %w[embedding kg_extraction kg_consolidation summary character_profile narrative_extraction
                narrative_verification].freeze

  belongs_to :corpus_version
  belongs_to :pipeline_run
  has_many :chunk_extractions

  validates :purpose, inclusion: { in: PURPOSES }

  def readonly?
    super || (persisted? && status_in_database != "in_flight")
  end

  def succeed!(response:, input_tokens:, output_tokens:, cost_usd:, **details)
    update!(status: "succeeded", response: response, response_sha256: response && Digest::SHA256.hexdigest(response),
            input_tokens: input_tokens, output_tokens: output_tokens, cost_usd: cost_usd, **details)
  end

  def fail!(message, **details)
    update!(status: "failed", error_message: message, **details)
  end
end
