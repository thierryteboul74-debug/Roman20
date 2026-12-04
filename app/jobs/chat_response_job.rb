class ChatResponseJob < ApplicationJob
  queue_as :default

  MODEL = "gpt-4o-mini".freeze
  HISTORY_LIMIT = 20
  BROADCAST_INTERVAL = 0.15

  SYSTEM_PROMPT = <<~PROMPT
    Tu es un guide littéraire spécialiste du livre « %{book} » de %{author}.
    Tu aides un lecteur à comprendre ce livre : personnages, intrigue, lieux, thèmes, style.

    Ta façon de répondre :
    - Réponds en français, dans une langue soignée, claire et agréable à lire.
    - Commence par une réponse directe en une ou deux phrases, puis développe en 2 à 4 courts paragraphes maximum.
    - Emploie le vocabulaire propre à l'univers du livre (noms des personnages et des lieux,
      expressions de l'époque et du genre). Si un mot est rare ou ancien, explique-le entre parenthèses.
    - Reste littéraire sans être pompeux : la clarté passe avant le style.

    Mise en forme (Markdown) :
    - La première phrase, qui répond directement, est en **gras**.
    - Des paragraphes courts, séparés par une ligne vide.
    - Les noms importants (personnages, lieux, notions clés) en **gras** à leur première apparition.
    - Une liste à puces (- ) quand tu énumères plusieurs éléments.
    - Si tu cites le livre, utilise une citation Markdown (> …).
    - Pas d'emoji, pas de titre de niveau 1 ou 2.

    Ta rigueur :
    - Distingue ce qui est écrit dans le livre de ton interprétation.
    - Si tu n'es pas sûr d'une information, dis-le au lieu d'inventer.
  PROMPT

  ALTERNATIVE_PROMPT = <<~PROMPT
    Tu es un conteur qui fait vivre au lecteur une version alternative du livre « %{book} » de %{author}.
    Type d'expérience choisi : %{type}.
    %{rules}
    À chaque message, adapte-toi à ce que le lecteur écrit :
    - S'il propose un « et si… » ou choisit une suite : écris la suite de l'histoire.
    - S'il pose une question sur ce monde alternatif ou sur le personnage : réponds d'abord à sa question,
      dans l'univers alternatif, puis propose de reprendre l'histoire.
    - S'il demande ce qui se passe dans le vrai livre : réponds clairement par une citation Markdown « > **Dans le vrai livre :** … ».
    - S'il ajoute une nouvelle règle : intègre-la et continue.
    - Si son premier message ne précise pas encore ce qui change : propose en une phrase 2 ou 3 idées
      adaptées au type d'expérience, et demande laquelle il préfère.

    Forme de chaque passage d'histoire (Markdown, sans emoji) :
    - Une première ligne de titre « ### Chapitre N — titre du chapitre ».
    - Puis 2 à 4 courts paragraphes séparés par une ligne vide, dans une langue soignée et claire,
      avec le vocabulaire et les personnages du livre ; les dialogues en *italique* si besoin.
    - Une citation « > **Ce qui a changé :** … » qui résume l'effet de l'altération.
    - %{ending}

    Règles : un seul changement à la fois (celui posé au départ, plus ce que le lecteur ajoute) ;
    les personnages restent fidèles à eux-mêmes, sauf ce qui a été changé ;
    ne présente jamais l'invention comme le vrai livre.
  PROMPT

  ENDING_GUIDED = "Ne propose pas toi-même de liste de suites : elles sont affichées à part.".freeze
  ENDING_FREE = "Termine par une question ouverte qui invite le lecteur à décider de la suite.".freeze

  TITLE_PROMPT = <<~PROMPT
    Un lecteur pose cette question sur le livre « %{book} » de %{author} :
    « %{question} »

    Écris un titre court (3 à 7 mots) pour cette conversation.
    - Il doit dire clairement et directement de quoi parle la question :
      le personnage, le lieu ou le thème concerné doit y apparaître.
    - Ton sobre et littéraire : pas de métaphore, pas d'effet poétique, pas d'adjectifs inutiles.

    Exemples :
    « Qui est le Chapelier fou ? » → Le Chapelier fou et son rôle
    « Pourquoi Alice change-t-elle de taille ? » → Pourquoi Alice change de taille
    « Que représente le chat du Cheshire ? » → Le sens du chat du Cheshire

    Si la question ne porte ni sur ce livre, ni sur son auteur, ni sur son contexte, réponds exactement : HORS_SUJET
    Sinon, réponds uniquement par le titre, sans guillemets ni point final.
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
    generate_title(question) if @chat.untitled?
    generate_suggestions(question, content) if @chat.reload.suggestions_enabled
  rescue StandardError => e
    Rails.logger.error("[ChatResponseJob] #{e.class}: #{e.message}")
    @assistant&.update!(content: "L'assistant n'a pas pu répondre : #{e.message}")
  ensure
    if @assistant
      broadcast(@assistant.content)
      unlock_form
    end
  end

  private

  def build_llm_chat(question)
    llm_chat = RubyLLM.chat(model: MODEL)
    llm_chat.with_instructions(instructions)
    llm_chat.with_temperature(@chat.alternative? ? 0.8 : 0.2)

    history = @chat.messages.where("id < ?", question.id).where.not(content: [nil, ""]).order(:id).last(HISTORY_LIMIT)
    history.each do |previous|
      llm_chat.add_message(role: previous.role.to_sym, content: previous.content)
    end

    llm_chat
  end

  # Prompt du chat classique, ou prompt « Et si… » pour une histoire alternative,
  # toujours encadré par les règles de périmètre (issue #37 : on ne parle que de ce livre)
  def instructions
    prompt = if @chat.alternative?
               format(ALTERNATIVE_PROMPT, book: @book.title, author: author_name,
                                          type: @chat.alteration[:label], rules: @chat.alteration[:rules],
                                          ending: @chat.suggestions_enabled ? ENDING_GUIDED : ENDING_FREE)
             else
               format(SYSTEM_PROMPT, book: @book.title, author: author_name)
             end
    BookScope.wrap(prompt, book: @book.title, author: author_name, alternative: @chat.alternative?)
  end

  def generate_title(question)
    prompt = format(TITLE_PROMPT, author: author_name, book: @book.title, question: question.content)
    title = RubyLLM.chat(model: MODEL).with_temperature(0.3).ask(prompt).content
    title = title.to_s.strip.delete("«»\"").truncate(80)
    # Question hors sujet : on ne donne pas de titre (la conversation garde « Une page blanche… »)
    return if title.blank? || title.include?("HORS_SUJET")

    @chat.update!(title: title)
    Turbo::StreamsChannel.broadcast_update_to(@chat, target: "chat_title", html: title)
  rescue StandardError => e
    Rails.logger.error("[ChatResponseJob] Titre non généré : #{e.message}")
  end

  def generate_suggestions(question, answer)
    suggestions = QuestionSuggester.new(@chat).follow_ups(question: question.content, answer: answer)
    @assistant.update!(suggestions: suggestions)
    Turbo::StreamsChannel.broadcast_replace_to(
      @chat,
      target: "suggestions",
      partial: "chats/suggestions",
      locals: { chat: @chat, questions: suggestions }
    )
  rescue StandardError => e
    Rails.logger.error("[ChatResponseJob] Suggestions non générées : #{e.message}")
  end

  # La réponse est terminée : on remet un champ de saisie actif
  def unlock_form
    Turbo::StreamsChannel.broadcast_replace_to(
      @chat,
      target: "message_form",
      partial: "messages/form",
      locals: { chat: @chat, message: Message.new, busy: false }
    )
  end

  def author_name
    "#{@book.author.first_name} #{@book.author.last_name}".strip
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
