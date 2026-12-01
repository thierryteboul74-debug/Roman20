class MessagesController < ApplicationController
  MODEL = "claude-haiku-5-5".freeze

  SYSTEM_PROMPT = <<~PROMPT
    Tu es un assistant de lecture. Tu aides l'utilisateur à comprendre le livre
    qu'il a importé : personnages, intrigue, thèmes, auteur.
    Réponds en français, de façon claire et concise.
    Distingue ce qui est écrit dans le livre de ton interprétation.
    Si tu n'es pas sûr d'une information, dis-le au lieu d'inventer.
  PROMPT

  def create
    @chat = current_user.chats.find(params[:chat_id])
    @book = @chat.book

    @message = Message.new(message_params)
    @message.chat = @chat
    @message.role = "user"

    if @message.save
      begin
        response = ask_llm
        Message.create!(role: "assistant", content: response.content, chat: @chat)
        @chat.touch
        redirect_to book_chat_path(@book, @chat)
      rescue RubyLLM::Error => e
        redirect_to book_chat_path(@book, @chat), alert: "L'assistant n'a pas pu répondre : #{e.message}"
      end
    else
      @messages = @chat.messages.order(:created_at)
      render "chats/show", status: :unprocessable_entity
    end
  end

  private

  def message_params
    params.require(:message).permit(:content)
  end

  def ask_llm
    llm_chat = RubyLLM.chat(model: MODEL, provider: :anthropic, assume_model_exists: true)
    llm_chat.with_instructions(instructions)
    llm_chat.with_temperature(0.2)

    @chat.messages.where.not(id: @message.id).order(:created_at).each do |previous|
      llm_chat.add_message(role: previous.role.to_sym, content: previous.content)
    end

    llm_chat.ask(@message.content)
  end

  def instructions
    "#{SYSTEM_PROMPT}\nLe livre s'intitule : « #{@book.title} »."
  end
end
