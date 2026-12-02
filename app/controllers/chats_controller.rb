class ChatsController < ApplicationController
  before_action :set_book, only: [:index, :create]
  before_action :set_chat, only: [:show, :destroy, :theme, :toggle_suggestions]

  def index
    # Seulement les conversations qui ont au moins un message, de la plus récemment active à la plus ancienne
    @chats = current_user.chats.where(book: @book).where.associated(:messages).distinct.order(updated_at: :desc)
  end

  def show
    @book = @chat.book
    @messages = @chat.messages.order(:created_at)
    @message = Message.new
    @questions = @chat.current_suggestions
  end

  def create
    current_user.books << @book unless current_user.books.include?(@book)

    # On réutilise la page blanche existante (conversation sans message) au lieu d'en créer une nouvelle
    @chat = current_user.chats.where(book: @book).where.missing(:messages).first ||
            Chat.new(book: @book, user: current_user, title: Chat::DEFAULT_TITLE)

    if @chat.persisted? || @chat.save
      redirect_to book_chat_path(@book, @chat)
    else
      redirect_to book_chats_path(@book), alert: "Impossible de créer la conversation."
    end
  end

  # PATCH /chats/:id/theme : l'utilisateur choisit un thème -> l'IA propose des questions.
  # Sans thème (params[:theme] vide) : on revient à la liste des thèmes.
  def theme
    if params[:theme].blank?
      @chat.update!(theme: nil)
      questions = []
    elsif Chat::THEMES.key?(params[:theme])
      @chat.update!(theme: params[:theme])
      questions = suggest_for_theme
    else
      return head :unprocessable_entity
    end

    render turbo_stream: turbo_stream.replace("suggestions", partial: "chats/suggestions",
                                                             locals: { chat: @chat, questions: questions })
  end

  # PATCH /chats/:id/toggle_suggestions : active ou désactive le mode libre pour cette conversation
  def toggle_suggestions
    @chat.update!(suggestions_enabled: !@chat.suggestions_enabled)

    render turbo_stream: [
      turbo_stream.replace("suggestions_toggle", partial: "chats/suggestions_toggle", locals: { chat: @chat }),
      turbo_stream.replace("suggestions", partial: "chats/suggestions",
                                          locals: { chat: @chat, questions: @chat.current_suggestions })
    ]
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

  def suggest_for_theme
    QuestionSuggester.new(@chat).for_theme(@chat.theme)
  rescue StandardError => e
    Rails.logger.error("[ChatsController] Suggestions indisponibles : #{e.message}")
    []
  end
end
