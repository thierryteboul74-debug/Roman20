class ChatsController < ApplicationController
  before_action :set_book, only: [:index, :new, :create]
  before_action :set_chat, only: [:persona, :spoiler_guard]
  # Conversation supprimée entre-temps (autre onglet, page restaurée par « Retour ») : pas de page d'erreur
  before_action :find_chat_or_recover, only: [:show, :destroy]
  # Les pages du chat font partie de l'univers du livre (navigation : livre actif)
  before_action -> { enter_universe(@book) }, only: [:index, :new]

  # GET /books/:book_id/chats : deux onglets, conversations classiques ou histoires alternatives (?mode=alternative)
  def index
    @mode = params[:mode] == "alternative" ? "alternative" : "discussion"
    # Seulement les conversations qui ont au moins un message, de la plus récemment active à la plus ancienne
    @chats = current_user.chats.where(book: @book, mode: @mode)
                         .where.associated(:messages).distinct.order(updated_at: :desc)
  end

  def show
    @chat.update!(suggestions_enabled: true) unless @chat.suggestions_enabled
    @book = @chat.book
    enter_universe(@book)
    @messages = @chat.messages.order(:created_at)
    # ?question=… : question proposée depuis le graphe, pré-remplie ; c'est le lecteur qui décide de l'envoyer
    @message = Message.new(content: params[:question].to_s.strip.first(500).presence)
    prepare_discovery_questions unless @chat.alternative?
    # Histoire vide créée avant le Narrative Backbone : ses points de départ en sont tirés désormais
    (prepare_starters && @chat.save!) if Roman::WhatIf::Starters.needed?(@chat)
    @questions = @chat.current_suggestions
    # Colonne de gauche : les conversations du même livre et du même type (avec au moins un message)
    # Chat de l'Explorer (turbo-frame « explorer_chat ») : la conversation en version compacte, à côté de la carte
    return unless turbo_frame_request_id == "explorer_chat"

    # Onglets « Discuter » et « Et si… ? » : la conversation classique reste à un clic, même depuis une histoire alternative
    render partial: "chats/panel", locals: { book: @book, chat: @chat, messages: @messages, message: @message,
                                             questions: @questions, discussion_chat: discussion_chat_for(@book, @chat) }
  end

  # GET /books/:book_id/chats/new : choisir le type d'histoire alternative (« Et si… »)
  def new
  end

  # POST /books/:book_id/chats
  # Sans paramètre : conversation classique. Avec mode=alternative : histoire « Et si… ».
  # question (depuis le graphe, ou « Et si… » + point de départ) : pré-remplie, jamais envoyée automatiquement.
  def create
    current_user.books << @book unless current_user.books.include?(@book)

    mode = params[:mode] == "alternative" ? "alternative" : "discussion"
    alteration_type = mode == "alternative" ? params[:alteration_type] : nil

    if mode == "alternative" && !Chat::OFFERED_ALTERATION_TYPES.key?(alteration_type)
      return redirect_to new_book_chat_path(@book), alert: "Choisis ce que tu veux imaginer."
    end

    # « Parler avec… » un personnage (entity_id) : chaque personnage a sa propre conversation
    character = character_for(@book, params[:entity_id]) if mode == "discussion"

    # On réutilise la page blanche existante (même mode, même type, sans message, sans personnage choisi)
    # au lieu d'en créer une nouvelle
    @chat = (character && chat_with_character(@book, character)) ||
            current_user.chats.where(book: @book, mode: mode, alteration_type: alteration_type)
                        .where("COALESCE(setup -> 'persona' ->> 'kind', '') <> 'character'")
                        .where.missing(:messages).first ||
            Chat.new(book: @book, user: current_user, title: Chat::DEFAULT_TITLE,
                     mode: mode, alteration_type: alteration_type)

    # Case « Me proposer des suggestions » : décochée = "0" (mode libre). Par défaut, les suggestions sont activées.
    # Roman 2.0 : les suggestions sont toujours activées.
    @chat.suggestions_enabled = true
    # Né dans l'Explorer (bouton « Nouvelle conversation » de son chat) ou dans le Chat : l'historique la rouvrira là
    explorer = mode == "discussion" && params[:origin] == Chat::EXPLORER_ORIGIN
    @chat.setup = explorer ? @chat.setup.merge("origin" => Chat::EXPLORER_ORIGIN) : @chat.setup.except("origin")
    prepare_starters if Roman::WhatIf::Starters.needed?(@chat)

    if @chat.save
      greet_character(@chat) if character && @chat.messages.none?
      question = params[:question].to_s.strip.presence # pré-remplie dans le champ, jamais envoyée (« Et si… » compris)
      redirect_to book_chat_path(@book, @chat, question: question)
    else
      redirect_to book_chats_path(@book), alert: "Impossible de créer la conversation."
    end
  end

  # PATCH /chats/:id/theme : l'utilisateur choisit un thème -> l'IA propose des questions.
  # Sans thème (params[:theme] vide) : on revient à la liste des thèmes.

  # PATCH /chats/:id/toggle_suggestions : active ou désactive le mode libre pour cette conversation

  # PATCH /chats/:id/persona : qui répond dans cette conversation (kind : narrator, author, character + entity_id).
  # Effet immédiat sur la prochaine réponse ; les réponses déjà données gardent leur étiquette.
  def persona
    graph = @chat.book.active_graph_version
    entity = graph&.entities&.find_by(id: params[:entity_id]) if params[:kind] == "character"
    value = Roman::Rag::Perspective.setup_value(params[:kind].to_s, entity)
    return head :unprocessable_entity if @chat.alternative? || value.nil?

     # Chat de l'Explorer : changer d'interlocuteur ouvre SA conversation (page blanche, ou reprise là où on en était)
    if turbo_frame_request_id == "explorer_chat"
      chat = chat_for_persona(@chat, value, entity)
      return redirect_to book_chat_path(chat.book, chat), status: :see_other
    end

    @chat.update!(setup: @chat.setup.merge("persona" => value))
    render_perspective
  end

  # PATCH /chats/:id/spoiler_guard : active (enabled=1) ou désactive l'anti-spoiler de cette conversation.
  # Sans marque-page, l'activation passe par le choix du chapitre (BookmarksController).
  def spoiler_guard
    @chat.update!(setup: @chat.setup.merge("spoiler_guard" => params[:enabled] == "1"))
    # Histoire alternative pas encore commencée : des points de départ à la nouvelle limite de lecture
    Roman::WhatIf::Starters.refresh!(@chat)
    render_perspective
  end

  # DELETE /chats/:id
  # - une autre conversation que celle ouverte : on reste sur la page, la ligne disparaît (Turbo Stream) ;
  # - la conversation ouverte (current_chat_id) : on passe à la plus récente qui reste, sinon à la liste.
  # DELETE /chats/:id
# Depuis l'historique du roman : retour à l'historique.
# Depuis une conversation : comportement existant conservé.
def destroy
  book = @chat.book
  mode = @chat.alternative? ? "alternative" : nil
  deleting_open_chat = params[:current_chat_id].to_i == @chat.id
  from_history = params[:from_history] == "1"

  if from_history
    if @chat.destroy
      redirect_to universe_book_path(book, anchor: "universe-resume-title"),
                  notice: "Conversation supprimée.",
                  status: :see_other
    else
      redirect_to universe_book_path(book, anchor: "universe-resume-title"),
                  alert: "Impossible de supprimer la conversation.",
                  status: :see_other
    end

    return
  end

  @chat.destroy

  if deleting_open_chat
    next_chat = current_user.chats.where(book: book, mode: @chat.mode)
                            .where.associated(:messages)
                            .distinct
                            .order(updated_at: :desc)
                            .first

    redirect_to(
      next_chat ? book_chat_path(book, next_chat) : book_chats_path(book, mode: mode),
      status: :see_other
    )
  else
    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.remove(
          helpers.dom_id(@chat, :item)
        )
      end

      format.html do
        redirect_to book_chats_path(book, mode: mode),
                    notice: "Conversation supprimée.",
                    status: :see_other
      end
    end
  end
end

  private

  # Le personnage (du graphe actif du livre) désigné par « Parler avec… », ou nil
  def character_for(book, entity_id)
    return if entity_id.blank?

    book.active_graph_version&.entities&.find_by(id: entity_id, entity_type: "character")
  end

  # La conversation la plus récente avec ce personnage ; sinon une nouvelle, où il est déjà choisi pour répondre
  def chat_with_character(book, character)
    chats = current_user.chats.where(book: book, mode: "discussion")
    chats.where("setup -> 'persona' ->> 'entity_id' = ?", character.id.to_s)
         .or(chats.where("setup -> 'persona' ->> 'entity_key' = ?", character.normalized_name))
         .order(updated_at: :desc).first ||
      Chat.new(book: book, user: current_user, title: Chat::DEFAULT_TITLE, mode: "discussion",
               setup: { "persona" => Roman::Rag::Perspective.setup_value("character", character) })
  end

  # Explorer : la conversation de l'interlocuteur choisi (Auteur, Narrateur ou un personnage).
  # - on est déjà dans la sienne : on y reste ;
  # - le lecteur lui a déjà parlé (au moins un message) : sa conversation la plus récente, reprise là où elle en était ;
  # - sinon, une page blanche : la conversation d'ici si elle est encore vide, sinon une nouvelle.
  # Sans persona enregistrée, une conversation est celle du Narrateur (Roman::Rag::Perspective::DEFAULT_KIND).
  def chat_for_persona(current, value, entity)
    chats = current_user.chats.discussions.where(book: current.book)
    same = if entity
      chats.where("setup -> 'persona' ->> 'entity_id' = ?", entity.id.to_s)
           .or(chats.where("setup -> 'persona' ->> 'entity_key' = ?", entity.normalized_name))
    else
      chats.where("COALESCE(setup -> 'persona' ->> 'kind', ?) = ?", Roman::Rag::Perspective::DEFAULT_KIND, value["kind"])
    end
    return current if same.exists?(current.id)
    found = same.where(id: Message.select(:chat_id)).order(updated_at: :desc).first
    return found if found
    chat = current.messages.exists? ? chats.new(title: Chat::DEFAULT_TITLE, mode: "discussion") : current
    chat.setup = chat.setup.merge("persona" => value, "origin" => Chat::EXPLORER_ORIGIN)
    # L'anti-spoiler choisi dans la conversation d'où l'on vient suit le lecteur
    chat.setup = chat.setup.merge("spoiler_guard" => current.setup["spoiler_guard"]) unless current.setup["spoiler_guard"].nil?
    chat.save!
    chat
  end

  # Première fois avec ce personnage : il se présente. Le message est écrit tout de suite ; c'est l'affichage
  # (messages/_message, components/_chat.scss) qui montre d'abord « … est en train d'écrire… » pendant 2 secondes.
  def greet_character(chat)
    persona = Roman::Rag::Perspective.for(chat).snapshot.merge("greeting" => true)
    chat.messages.create!(role: "assistant", persona: persona,
                          content: "Bonjour, je suis #{persona['label']}. Tu veux me poser une question ?")
    chat.touch
  end
  
  # La conversation classique du livre (onglet « Discuter ») : celle d'où l'on vient, sinon la plus récente, sinon une nouvelle
  def discussion_chat_for(book, chat)
    return chat if chat && !chat.alternative?

    discussions = current_user.chats.discussions.where(book: book)
    discussions.order(updated_at: :desc).first || discussions.create!(title: Chat::DEFAULT_TITLE, mode: "discussion")
  end

  def render_perspective
    respond_to do |format|
      format.turbo_stream { render turbo_stream: helpers.perspective_streams(@chat) }
      format.html { redirect_to book_chat_path(@chat.book, @chat), status: :see_other }
    end
  end

  def set_book
    @book = Book.find(params[:book_id])
  end

  def set_chat
    @chat = current_user.chats.find(params[:id])
  end

  # show : vers la dernière conversation du livre (ou la liste), avec un message.
  # destroy : déjà supprimée = résultat atteint ; la ligne disparaît (ou on quitte la conversation ouverte).
    def find_chat_or_recover
    @chat = current_user.chats.find_by(id: params[:id])
    return if @chat

    gone = "Cette conversation a été supprimée."

    # Suppression depuis l'historique du roman
    if action_name == "destroy" && params[:from_history] == "1"
      book = Book.visible_to(current_user).find_by(id: params[:book_id])

      destination = if book
        universe_book_path(book, anchor: "universe-resume-title")
      else
        books_path
      end

      return redirect_to destination, notice: gone, status: :see_other
    end

    # Récupération depuis une conversation
    if action_name == "destroy" && params[:current_chat_id].to_i != params[:id].to_i
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.remove("item_chat_#{params[:id].to_i}")
        end

        format.html do
          redirect_back fallback_location: books_path,
                        notice: gone,
                        status: :see_other
        end
      end
     else
      redirect_to recovery_path, notice: gone, status: :see_other
     end
  end

  # Après une conversation introuvable : la plus récente du même livre, sinon l'univers du livre
  def recovery_path
    book = Book.visible_to(current_user).find_by(id: params[:book_id]) ||
           current_user.chats.find_by(id: params[:current_chat_id])&.book
    return books_path unless book

    latest = current_user.chats.discussions.where(book: book).where.associated(:messages).order(updated_at: :desc).first
    latest ? book_chat_path(book, latest) : universe_book_path(book)
  end

  # Génère et conserve les trois premières questions
# d'une conversation classique.
  def prepare_discovery_questions
    return if @chat.messages.exists?
    return if @chat.setup["discovery_questions"].present?

    questions = QuestionSuggester.new(@chat).discovery_questions

    return if questions.blank?

    @chat.update!(
      setup: @chat.setup.merge(
        "discovery_questions" => questions
      )
    )
  rescue StandardError => e
    Rails.logger.error(
      "[ChatsController] Suggestions initiales non générées : #{e.message}"
    )
  end

  # Les 3 points de départ d'une nouvelle histoire alternative, tirés du Narrative Backbone (Roman::WhatIf::Starters)
  def prepare_starters
    Roman::WhatIf::Starters.assign(@chat)
  end
end
