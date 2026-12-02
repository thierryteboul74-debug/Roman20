class MessagesController < ApplicationController
  def create
    @chat = current_user.chats.find(params[:chat_id])
    @book = @chat.book

    @message = Message.new(message_params)
    @message.chat = @chat
    @message.role = "user"

    if @message.save
      @assistant_message = @chat.messages.create!(role: "assistant", content: "")
      ChatResponseJob.perform_later(@assistant_message.id)

      respond_to do |format|
        format.turbo_stream
        format.html { redirect_to book_chat_path(@book, @chat) }
      end
    else
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace("message_form", partial: "messages/form",
                                                    locals: { chat: @chat, message: @message }),
                 status: :unprocessable_entity
        end
        format.html do
          @messages = @chat.messages.order(:created_at)
          render "chats/show", status: :unprocessable_entity
        end
      end
    end
  end

  private

  def message_params
    params.require(:message).permit(:content)
  end
end
