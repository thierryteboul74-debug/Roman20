# Roman 2.0 : un échange du chat RAG : la question, la réponse et le contexte qui l'a produite
# (answer_records.payload, voir Roman::Rag::AnswerPayload).
class RagTurn
  attr_reader :question, :answer, :use

  # Échanges d'une conversation, du plus récent au plus ancien. Une question sans réponse est ignorée.
  def self.for(chat)
    messages = chat.messages.where.not(content: [nil, ""]).order(:id).to_a
    uses = AnswerRecordUse.where(message_id: messages.map(&:id)).includes(:answer_record).index_by(&:message_id)
    turns = messages.each_cons(2).filter_map do |question, answer|
      new(question, answer, uses[answer.id]) if question.role == "user" && answer.role == "assistant"
    end
    turns.reverse
  end

  def initialize(question, answer, use)
    @question = question
    @answer = answer
    @use = use
  end

  def record = use&.answer_record
  def payload = record&.payload || {}
  def analysis = payload["analysis"] || {}
  def entities = Array(payload["entities"])
  def passages = Array(payload["passages"])
  def summaries = Array(payload["summaries"])
  def facts = Array(payload["facts"])
  def timeline = Array(payload["timeline"])
  def itinerary = Array(payload["itinerary"])

  # Source correspondant à un libellé cité ([S2], [C12], [M30], [R], [F1]), ou nil si elle n'a pas été transmise.
  def source(label)
    @sources ||= (passages + summaries + facts).index_by { |source| source["label"] }
    @sources[label]
  end
end
