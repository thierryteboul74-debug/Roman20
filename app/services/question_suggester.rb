# Demande à l'IA des idées de questions pour guider l'utilisateur.
class QuestionSuggester
  MODEL = "gpt-4o-mini".freeze

  THEME_PROMPT = <<~PROMPT
    Tu aides un lecteur à explorer le livre « %{book} » de %{author}.
    Thème choisi : %{theme}, c'est-à-dire %{focus}.

    Propose %{count} questions qu'un lecteur pourrait poser sur ce thème, propres à ce livre précis.
    Chaque question est courte (12 mots maximum), claire et donne envie d'en savoir plus.
    Réponds uniquement par un tableau JSON de chaînes, par exemple : ["Question 1 ?", "Question 2 ?"]
  PROMPT

  FOLLOW_UP_PROMPT = <<~PROMPT
    Un lecteur discute du livre « %{book} » de %{author}.%{theme_line}

    Sa dernière question : « %{question} »
    La réponse qu'il a reçue : « %{answer} »
    Questions déjà posées dans la conversation : %{asked}

    Propose exactement %{count} nouvelles questions qui prolongent sa réflexion, dans cet ordre :
    1. une question qui approfondit un élément précis de la réponse qu'il vient de lire ;
    2. une question qui reste dans le même fil (le thème suivi), sous un autre angle ;
    3. une question qui ouvre une piste voisine, toujours liée à ce fil.
    Elles doivent être différentes des questions déjà posées, courtes (12 mots maximum) et propres à ce livre.
    Réponds uniquement par un tableau JSON de chaînes, par exemple : ["Question 1 ?", "Question 2 ?"]
  PROMPT

  STARTER_PROMPT = <<~PROMPT
    Tu aides un lecteur à imaginer une version alternative du livre « %{book} » de %{author}.
    Type d'expérience : %{type}, c'est-à-dire : %{description}

    Propose %{count} points de départ pour ce type d'expérience, propres à ce livre :
    de vrais personnages et de vrais moments du livre.
    Chaque point de départ est une phrase courte (15 mots maximum) que le lecteur peut envoyer telle quelle,
    sur le modèle de : « %{example} ».
    Réponds uniquement par un tableau JSON de chaînes, par exemple : ["Point de départ 1", "Point de départ 2"]
  PROMPT

  BRANCH_PROMPT = <<~PROMPT
    Un lecteur vit une version alternative du livre « %{book} » de %{author}.
    Type d'expérience : %{type}.

    Son dernier message : « %{question} »
    Le dernier passage de l'histoire : « %{answer} »

    Propose exactement %{count} suites « Et ensuite ? » qu'il pourrait envoyer telles quelles, dans cet ordre :
    1. une suite logique de ce qui vient de se passer ;
    2. une suite surprenante, mais cohérente avec l'univers du livre ;
    3. une question pour mieux comprendre ce monde alternatif ou les pensées du personnage.
    Chaque suite est courte (12 mots maximum).
    Réponds uniquement par un tableau JSON de chaînes, par exemple : ["Suite 1", "Suite 2"]
  PROMPT

  def initialize(chat)
    @chat = chat
    @book = chat.book
  end

  def for_theme(theme_key, count: 3)
    theme = Chat::THEMES.fetch(theme_key)
    ask(format(THEME_PROMPT, book: @book.title, author: author_name,
                             theme: theme[:label], focus: theme[:focus], count: count), count)
  end

  # Les points de départ d'une nouvelle histoire alternative (selon son type d'altération)
  def alternative_starters(count: 3)
    type = @chat.alteration
    ask(format(STARTER_PROMPT, book: @book.title, author: author_name, type: type[:label],
                               description: type[:description], example: type[:example], count: count), count)
  end

  def follow_ups(question:, answer:, count: 3)
    return branches(question: question, answer: answer, count: count) if @chat.alternative?

    theme_line = @chat.theme_label ? " Thème qu'il explore : #{@chat.theme_label}." : ""
    asked = @chat.messages.where(role: "user").order(:id).last(10).map(&:content).join(" / ")
    ask(format(FOLLOW_UP_PROMPT, book: @book.title, author: author_name, theme_line: theme_line,
                                 question: question, answer: answer.truncate(1500),
                                 asked: asked, count: count), count)
  end

  private

  # Les suites « Et ensuite ? » d'une histoire alternative
  def branches(question:, answer:, count:)
    ask(format(BRANCH_PROMPT, book: @book.title, author: author_name, type: @chat.alteration[:label],
                              question: question, answer: answer.truncate(1500), count: count), count)
  end

  # Chaque demande de pistes commence par la règle de périmètre (issue #37)
  def ask(prompt, count)
    prompt = "#{BookScope.suggestions_rule(book: @book.title, author: author_name)}\n#{prompt}"
    content = RubyLLM.chat(model: MODEL).with_temperature(0.7).ask(prompt).content.to_s
    parse(content).first(count)
  end

  # L'IA doit renvoyer un tableau JSON ; si ce n'est pas le cas, on découpe ligne par ligne.
  def parse(content)
    json = content[/\[.*\]/m]
    list = json ? JSON.parse(json) : content.lines
    list.map { |q| q.to_s.strip.sub(/\A[-*\d.)\s]+/, "").delete("«»\"").truncate(120) }.reject(&:blank?)
  rescue JSON::ParserError
    content.lines.map(&:strip).reject(&:blank?)
  end

  def author_name
    "#{@book.author.first_name} #{@book.author.last_name}".strip
  end
end
