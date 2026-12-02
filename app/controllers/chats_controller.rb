class ChatsController < ApplicationController
  before_action :set_book, only: [:index, :create]
  before_action :set_chat, only: [:show, :destroy]

  def index
    @chats = current_user.chats.where(book: @book).order(updated_at: :desc)
  end

  def show
    @book = @chat.book
    @messages = @chat.messages.order(:created_at)
    @message = Message.new
  end

  def create
    current_user.books << @book unless current_user.books.include?(@book)
    @chat = Chat.new(book: @book, user: current_user, title: "Conversation du #{Date.today.strftime('%d/%m/%Y')}")

    if @chat.save
      redirect_to book_chat_path(@book, @chat)
    else
      redirect_to book_chats_path(@book), alert: "Impossible de créer la conversation."
    end
  end

  def destroy
    book = @chat.book
    @chat.destroy
    redirect_to book_chats_path(book), notice: "Conversation supprimée.", status: :see_other
  end

  private

  def set_book
    @book = Book.find(params[:book_id])
  end

  def set_chat
    @chat = current_user.chats.find(params[:id])
  end
end
