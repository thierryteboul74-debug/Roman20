class ChatResponseJob < ApplicationJob
  queue_as :default

  MODEL = "gpt-4o-mini".freeze
  HISTORY_LIMIT = 20
  BROADCAST_INTERVAL = 0.15

  SYSTEM_PROMPT = <<~PROMPT
    Tu es un assistant de lecture. Tu aides l'utilisateur à comprendre le livre
    qu'il a importé : personnages, intrigue, thèmes, auteur.
    Réponds en français, de façon claire et concise.
    Distingue ce qui est écrit dans le livre de ton interprétation.
    Si tu n'es pas sûr d'une information, dis-le au lieu d'inventer.
  PROMPT

  def perform(assistant_message_id)
    @assistant = Message.find(assistant_message_id)
    @chat = @assistant.chat
    @book = @chat.book
    question = @chat.messages.where(role: "user").where("id < ?", @assistant.id).order(:id).last

    content = +""
    last_broadcast_at = Time.current - 1

    build_llm_chat(question).ask(question.content) do |chunk|
      next if chunk.content.blank?

      content << chunk.content
      if Time.current - last_broadcast_at > BROADCAST_INTERVAL
        broadcast(content)
        last_broadcast_at = Time.current
      end
    end

    @assistant.update!(content: content)
    @chat.touch
  rescue StandardError => e
    Rails.logger.error("[ChatResponseJob] #{e.class}: #{e.message}")
    @assistant&.update!(content: "L'assistant n'a pas pu répondre : #{e.message}")
  ensure
    broadcast(@assistant.content) if @assistant
  end

  private

  def build_llm_chat(question)
    llm_chat = RubyLLM.chat(model: MODEL)
    llm_chat.with_instructions("#{SYSTEM_PROMPT}\nLe livre s'intitule : « #{@book.title} ».")
    llm_chat.with_temperature(0.2)

    history = @chat.messages.where("id < ?", question.id).where.not(content: [nil, ""]).order(:id).last(HISTORY_LIMIT)
    history.each do |previous|
      llm_chat.add_message(role: previous.role.to_sym, content: previous.content)
    end

    llm_chat
  end

  def broadcast(text)
    @assistant.content = text
    Turbo::StreamsChannel.broadcast_replace_to(
      @chat,
      target: ActionView::RecordIdentifier.dom_id(@assistant),
      partial: "messages/message",
      locals: { message: @assistant }
    )
  end
end
