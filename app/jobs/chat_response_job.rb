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

    Ta rigueur :
    - Distingue ce qui est écrit dans le livre de ton interprétation.
    - Si tu n'es pas sûr d'une information, dis-le au lieu d'inventer.
    - Si la question ne concerne pas le livre, ramène poliment la conversation vers lui.
  PROMPT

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

    Réponds uniquement par le titre, sans guillemets ni point final.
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
    broadcast(@assistant.content) if @assistant
  end

  private

  def build_llm_chat(question)
    llm_chat = RubyLLM.chat(model: MODEL)
    llm_chat.with_instructions(format(SYSTEM_PROMPT, book: @book.title, author: author_name))
    llm_chat.with_temperature(0.2)

    history = @chat.messages.where("id < ?", question.id).where.not(content: [nil, ""]).order(:id).last(HISTORY_LIMIT)
    history.each do |previous|
      llm_chat.add_message(role: previous.role.to_sym, content: previous.content)
    end

    llm_chat
  end

  def generate_title(question)
    prompt = format(TITLE_PROMPT, author: author_name, book: @book.title, question: question.content)
    title = RubyLLM.chat(model: MODEL).with_temperature(0.3).ask(prompt).content
    title = title.to_s.strip.delete("«»\"").truncate(80)
    return if title.blank?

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
