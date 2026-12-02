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

  def initialize(chat)
    @chat = chat
    @book = chat.book
  end

  def for_theme(theme_key, count: 3)
    theme = Chat::THEMES.fetch(theme_key)
    ask(format(THEME_PROMPT, book: @book.title, author: author_name,
                             theme: theme[:label], focus: theme[:focus], count: count), count)
  end

  def follow_ups(question:, answer:, count: 3)
    theme_line = @chat.theme_label ? " Thème qu'il explore : #{@chat.theme_label}." : ""
    asked = @chat.messages.where(role: "user").order(:id).last(10).map(&:content).join(" / ")
    ask(format(FOLLOW_UP_PROMPT, book: @book.title, author: author_name, theme_line: theme_line,
                                 question: question, answer: answer.truncate(1500),
                                 asked: asked, count: count), count)
  end

  private

  def ask(prompt, count)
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
