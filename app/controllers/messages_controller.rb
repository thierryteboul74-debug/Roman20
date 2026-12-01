class MessagesController < ApplicationController
  SYSTEM_PROMPT = <<~PROMPT
    Tu es un assistant de lecture. Tu aides l'utilisateur à comprendre le livre
    qu'il a importé : personnages, intrigue, thèmes, auteur.
    Réponds en français, de façon claire et concise.
  PROMPT

  def create
    @book = Book.find(params[:book_id])
    @chat = current_user.chats.find(params[:chat_id])

    @message = Message.new(message_params)
    @message.chat = @chat
    @message.role = "user"

    if @message.save
      ruby_llm_chat = RubyLLM.chat(model: "gpt-4o-mini")
      response = ruby_llm_chat
                   .with_instructions(instructions)
                   .ask(@message.content)

      Message.create!(role: "assistant", content: response.content, chat: @chat)
      redirect_to book_chat_path(@book, @chat)
    else
      @messages = @chat.messages.order(:created_at)
      render "chats/show", status: :unprocessable_entity
    end
  end

  private

  def message_params
    params.require(:message).permit(:content)
  end

  def instructions
    "#{SYSTEM_PROMPT}\nLe livre s'intitule : #{@book.title}."
  end
end
