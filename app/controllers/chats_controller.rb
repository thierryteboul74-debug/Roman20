class ChatsController < ApplicationController
  before_action :set_book, only: [:index, :new, :create]
  before_action :set_chat, only: [:show, :destroy, :theme, :toggle_suggestions]

  # GET /books/:book_id/chats : deux onglets, conversations classiques ou histoires alternatives (?mode=alternative)
  def index
    @mode = params[:mode] == "alternative" ? "alternative" : "discussion"
    # Seulement les conversations qui ont au moins un message, de la plus récemment active à la plus ancienne
    @chats = current_user.chats.where(book: @book, mode: @mode)
                         .where.associated(:messages).distinct.order(updated_at: :desc)
  end

  def show
    @book = @chat.book
    @messages = @chat.messages.order(:created_at)
    # ?question=… : question proposée depuis le graphe, pré-remplie ; c'est le lecteur qui décide de l'envoyer
    @message = Message.new(content: params[:question].to_s.strip.first(500).presence)
    @questions = @chat.current_suggestions
    # Colonne de gauche : les conversations du même livre et du même type (avec au moins un message)
    @sidebar_chats = current_user.chats.where(book: @book, mode: @chat.mode)
                                 .where.associated(:messages).distinct.order(updated_at: :desc)
  end

  # GET /books/:book_id/chats/new : choisir le type d'histoire alternative (« Et si… »)
  def new
  end

  # POST /books/:book_id/chats
  # Sans paramètre : conversation classique. Avec mode=alternative : histoire « Et si… ».
  # question (depuis le graphe) : pré-remplie dans la conversation classique, jamais envoyée automatiquement.
  def create
    current_user.books << @book unless current_user.books.include?(@book)

    mode = params[:mode] == "alternative" ? "alternative" : "discussion"
    alteration_type = mode == "alternative" ? params[:alteration_type] : nil

    if mode == "alternative" && !Chat::ALTERATION_TYPES.key?(alteration_type)
      return redirect_to new_book_chat_path(@book), alert: "Choisis ce que tu veux imaginer."
    end

    # On réutilise la page blanche existante (même mode, même type, sans message) au lieu d'en créer une nouvelle
    @chat = current_user.chats.where(book: @book, mode: mode, alteration_type: alteration_type)
                        .where.missing(:messages).first ||
            Chat.new(book: @book, user: current_user, title: Chat::DEFAULT_TITLE,
                     mode: mode, alteration_type: alteration_type)

    # Case « Me proposer des suggestions » : décochée = "0" (mode libre). Par défaut, les suggestions sont activées.
    @chat.suggestions_enabled = params[:suggestions_enabled] != "0"
    prepare_starters if @chat.alternative? && @chat.suggestions_enabled && @chat.setup["starters"].blank?

    if @chat.save
      question = params[:question].to_s.strip.presence if mode == "discussion"
      redirect_to book_chat_path(@book, @chat, question: question)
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

    # open: true : le lecteur vient de cliquer, on garde les suggestions ouvertes
    render turbo_stream: turbo_stream.replace("suggestions", partial: "chats/suggestions",
                                                             locals: { chat: @chat, questions: questions, open: true })
  end

  # PATCH /chats/:id/toggle_suggestions : active ou désactive le mode libre pour cette conversation
  def toggle_suggestions
    @chat.update!(suggestions_enabled: !@chat.suggestions_enabled)

    render turbo_stream: [
      turbo_stream.replace("suggestions_toggle", partial: "chats/suggestions_toggle", locals: { chat: @chat }),
      turbo_stream.replace("suggestions", partial: "chats/suggestions",
                                          locals: { chat: @chat, questions: @chat.current_suggestions, open: true })
    ]
  end

  # DELETE /chats/:id
  # - une autre conversation que celle ouverte : on reste sur la page, la ligne disparaît (Turbo Stream) ;
  # - la conversation ouverte (current_chat_id) : on passe à la plus récente qui reste, sinon à la liste.
  def destroy
    book = @chat.book
    mode = @chat.alternative? ? "alternative" : nil
    deleting_open_chat = params[:current_chat_id].to_i == @chat.id
    @chat.destroy

    if deleting_open_chat
      next_chat = current_user.chats.where(book: book, mode: @chat.mode)
                              .where.associated(:messages).distinct.order(updated_at: :desc).first
      redirect_to (next_chat ? book_chat_path(book, next_chat) : book_chats_path(book, mode: mode)), status: :see_other
    else
      respond_to do |format|
        format.turbo_stream { render turbo_stream: turbo_stream.remove(helpers.dom_id(@chat, :item)) }
        format.html { redirect_to book_chats_path(book, mode: mode), notice: "Conversation supprimée.", status: :see_other }
      end
    end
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

  # Les 3 points de départ proposés par l'IA pour une nouvelle histoire alternative
  def prepare_starters
    @chat.setup = @chat.setup.merge("starters" => QuestionSuggester.new(@chat).alternative_starters)
  rescue StandardError => e
    Rails.logger.error("[ChatsController] Points de départ indisponibles : #{e.message}")
  end
end
