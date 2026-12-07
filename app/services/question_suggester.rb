# Demande à l'IA des idées de questions pour guider l'utilisateur.
class QuestionSuggester
  MODEL = "gpt-4o-mini".freeze

    DISCOVERY_PROMPT = <<~PROMPT
    Tu aides un lecteur à explorer le livre « %{book} » de %{author}.

    Propose exactement 3 questions, dans cet ordre :

    1. PERSONNAGE : une question sur un personnage du roman.
      Choisis un personnage parmi les personnages principaux
      ou secondaires, en variant les personnages proposés.

    2. HISTOIRE : une question sur l'intrigue, un événement,
      un rebondissement ou un moment marquant du récit.

    3. UNIVERS : une question sur les lieux, l'époque,
      l'atmosphère, les traditions ou les règles du monde du livre.

    Chaque question doit être courte (12 mots maximum),
    claire, intéressante et propre à ce livre précis.

    Ne révèle pas directement les réponses.
    Respecte impérativement l'ordre des trois questions.

    Réponds uniquement par un tableau JSON de 3 chaînes,
    sans titre, sans catégorie et sans numérotation.

    Exemple : ["Question 1 ?", "Question 2 ?", "Question 3 ?"]
    PROMPT

  FOLLOW_UP_PROMPT = <<~PROMPT
  Un lecteur discute du livre « %{book} » de %{author}.

  Sa dernière question : « %{question} »
  La réponse qu'il a reçue : « %{answer} »
  Questions déjà posées dans la conversation : %{asked}

  Propose exactement 3 nouvelles questions, dans cet ordre :

  1. PERSONNAGE : une question sur un personnage du roman.
     Varie les personnages principaux et secondaires.
     Ne te limite pas au personnage du dernier échange.

  2. HISTOIRE : une question sur l'intrigue, un événement
     ou un rebondissement du récit.

  3. UNIVERS : une question sur les lieux, l'époque,
     l'atmosphère ou les règles du monde du livre.

  Tiens compte des échanges précédents lorsque c'est pertinent,
  tout en ouvrant de nouvelles pistes de découverte.

  Les questions doivent être différentes de celles déjà posées,
  courtes (12 mots maximum), claires et propres à ce livre.

  Respecte impérativement l'ordre des trois questions.

  Réponds uniquement par un tableau JSON de 3 chaînes,
  sans titre, sans catégorie et sans numérotation.

  Exemple : ["Question 1 ?", "Question 2 ?", "Question 3 ?"]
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

  # Les trois premières questions d'une conversation classique.
  def discovery_questions
    ask(
      format(
        DISCOVERY_PROMPT,
        book: @book.title,
        author: author_name
      ),
      3
    )
  end

  # Les points de départ d'une nouvelle histoire alternative (selon son type d'altération)
  def alternative_starters(count: 3)
    type = @chat.alteration
    ask(format(STARTER_PROMPT, book: @book.title, author: author_name, type: type[:label],
                               description: type[:description], example: type[:example], count: count), count)
  end

  def follow_ups(question:, answer:, count: 3)
    return branches(
      question: question,
      answer: answer,
      count: count
    ) if @chat.alternative?

    asked = @chat.messages
                .where(role: "user")
                .order(:id)
                .last(10)
                .map(&:content)
                .join(" / ")

    ask(
      format(
        FOLLOW_UP_PROMPT,
        book: @book.title,
        author: author_name,
        question: question,
        answer: answer.truncate(1500),
        asked: asked
      ),
      3
    )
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
