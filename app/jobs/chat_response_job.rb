# Réponse de l'assistant dans le chat des lecteurs (/books/:id/chats), affichée en flux.
#  - Discussion : Roman::Rag::Answerer : recherche hybride, rerank, contexte RAG
#    et faits du graphe de connaissances du livre de la conversation. Le modèle ne répond qu'à partir de ce
#    corpus ; sans graphe actif (livre pas encore prêt), aucune réponse n'est inventée.
#  - Histoire alternative (« Et si… ») : seule exception créative, prompt de conteur (inchangé).
class ChatResponseJob < ApplicationJob
  queue_as :default

  MODEL = "gpt-4o-mini".freeze
  HISTORY_LIMIT = 20
  BROADCAST_INTERVAL = 0.15

  NOT_READY = "Ce livre n'est pas encore prêt pour la discussion : son texte est encore en cours de traitement. " \
              "Reviens dans un moment.".freeze
  BUDGET_EXCEEDED = "L'assistant ne peut plus répondre pour le moment. Réessaie plus tard.".freeze
  FAILED = "L'assistant n'a pas pu répondre. Réessaie dans un instant.".freeze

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
    - Si son premier message ne précise pas encore ce qui change : choisis toi-même un changement plausible,
      adapté au type d'expérience, et raconte-le.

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

    @last_broadcast_at = Time.current - 1

    content = @chat.alternative? ? tell_alternative(question) : answer_from_corpus(question)
    return if content.blank?

    @chat.touch
    generate_title(question) if @chat.untitled?
    generate_suggestions(question, content) if @chat.reload.suggestions_enabled
  rescue AiBudget::Exceeded => e
    Rails.logger.warn("[ChatResponseJob] Budget IA atteint : #{e.message}")
    @assistant&.update!(content: BUDGET_EXCEEDED)
  rescue StandardError => e
    Rails.logger.error("[ChatResponseJob] #{e.class}: #{e.message}")
    @assistant&.update!(content: FAILED)
  ensure
    if @assistant
      broadcast(@assistant.content)
      unlock_form
    end
  end

  private

  # Discussion : réponse fondée uniquement sur le corpus du livre (RAG + graphe).
  # Les messages déjà créés (question du lecteur, réponse vide) sont remplis par l'Answerer.
  def answer_from_corpus(question)
    unless @book.active_graph_version
      @assistant.update!(content: NOT_READY)
      return nil
    end

    answerer = Roman::Rag::Answerer.new(@chat)
    answerer.call(question.content, question_message: question, answer_message: @assistant,
                                    on_chunk: ->(text) { stream(text) })
    # Journal d'exploration : la question enrichit le parcours du lecteur
    # et les fiches des entités du graphe.
    Roman::Rag::QuestionJournal.record(question.content, @assistant, answerer)
    @assistant.reload.content
  end

  # Histoire alternative : le conteur invente dans l'univers du livre (seule exception au corpus).
  # Le point de départ (suggestion du backbone ou idée libre) est fixé au premier message (Roman::WhatIf::Brief) ;
  # pour un moment du roman, la citation du texte précède le premier passage (CANON, jamais réécrite par le modèle).
  def tell_alternative(question)
    @brief = Roman::WhatIf::Brief.anchor!(@chat, question)
    @first_passage = !@chat.messages.where(role: "assistant").where("id < ?", @assistant.id).where.not(content: [nil, ""]).exists?
    content = @first_passage ? @brief.canon_prefix.dup : +""
    build_llm_chat(question).ask(question.content) do |chunk|
      next if chunk.content.nil? || chunk.content.empty? # un espace ou un saut de ligne seul compte aussi

      content << chunk.content
      stream(content)
    end
    @assistant.update!(content: content)
    content
  end

  def stream(text)
    return if Time.current - @last_broadcast_at <= BROADCAST_INTERVAL

    broadcast(text)
    @last_broadcast_at = Time.current
  end

  def build_llm_chat(question)
    llm_chat = RubyLLM.chat(model: MODEL)
    llm_chat.with_instructions(instructions)
    llm_chat.with_temperature(0.8)

    history = @chat.messages.where("id < ?", question.id).where.not(content: [nil, ""]).order(:id).last(HISTORY_LIMIT)
    history.each do |previous|
      llm_chat.add_message(role: previous.role.to_sym, content: previous.content)
    end

    llm_chat
  end

  # Prompt « Et si… » de l'histoire alternative, encadré par les règles de périmètre
  # (issue #37 : on ne parle que de ce livre)
  def instructions
    prompt = format(ALTERNATIVE_PROMPT, book: @book.title, author: author_name,
                                        type: @chat.alteration[:label], rules: @chat.alteration[:rules],
                                        ending: @chat.suggestions_enabled ? ENDING_GUIDED : ENDING_FREE)
    prompt += branch_context
    BookScope.wrap(prompt, book: @book.title, author: author_name, alternative: true)
  end

  # What If : le récit part de l'ÉTAT DE LA BRANCHE, pas seulement du premier message.
  #  - histoire du chat (Explorer, Chat) : le point de départ et le Narrative Backbone (Roman::WhatIf::Brief) ;
  #  - scénario de l'écran What If (masqué, Roman::WhatIf::Scenario) : divergence, conséquences, hypothèse choisie.
  def branch_context
    scenario = Roman::WhatIf::Scenario.new(@chat)
    return @brief&.instructions(first: @first_passage).to_s unless scenario.ready? && scenario.hypothesis

    analysis = scenario.analysis
    arc = Roman::WhatIf::Arc.new(@book, user: @chat.user)
    pivot = arc.find(scenario.event_key)
    past = pivot ? arc.before(pivot, 12).map { |node| "- #{node.title}" }.join("\n") : ""
    effects = Array(analysis["consequences"]).reject { |c| c["effect"] == "kept" }.first(8)
                                             .map { |c| "- #{c['explanation']}" }.join("\n")
    <<~BRANCH

      Déjà arrivé dans le roman avant la divergence (rien d'autre n'a encore eu lieu : un personnage que le héros
      rencontre plus tard dans le livre ne le connaît pas encore, un événement postérieur n'est pas un souvenir) :
      #{past.presence || '- le tout début du roman'}

      Branche à raconter (établie avant toi, respecte-la) :
      - Dans le roman : #{analysis['original']}
      - Divergence : #{scenario.divergence}
      - Ce qui change : #{analysis['change']}
      - Hypothèse choisie : #{scenario.hypothesis['title']} : #{scenario.hypothesis['summary']}
      Conséquences déjà établies :
      #{effects.presence || '- aucune conséquence majeure établie'}
      Commence la narration au moment de la divergence : écris le premier chapitre de cette version.
    BRANCH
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
