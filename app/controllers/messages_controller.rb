class MessagesController < ApplicationController
  def create
    @chat = current_user.chats.find(params[:chat_id])
    @book = @chat.book

    @message = Message.new(message_params)
    @message.chat = @chat
    @message.role = "user"

    if @message.save
      # Persona connue dès l'attente : l'étiquette (« L'auteur »…) est affichée tout de suite, la réponse
      # ne se décale pas quand elle arrive. Histoire alternative : pas de persona (conteur du What If).
      persona = @chat.alternative? ? {} : Roman::Rag::Perspective.for(@chat).snapshot
      @assistant_message = @chat.messages.create!(role: "assistant", content: "", persona: persona)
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

  # GET /chats/:chat_id/messages/:id/sources : les sources de la réponse, dans le tiroir de droite (turbo-frame)
  def sources
    chat = current_user.chats.find(params[:chat_id])
    @message = chat.messages.where(role: "assistant").find(params[:id])
    @groups = Roman::Rag::ReaderSources.new(@message).call
  end

  private

  def message_params
    params.require(:message).permit(:content)
  end
end
