# Mise en forme légère des réponses de l'IA (Markdown), sans gem :
# **gras**, *italique*, listes (- ou 1.), titres (# ou « Chapitre N — … »),
# citations (> …), paragraphes et retours à la ligne.
module MessagesHelper
  ALLOWED_TAGS = %w[p br strong em ul ol li h6 blockquote mark].freeze

  # Repères de sources du contexte RAG ([S2], [F1], [C12], [M3], [R], [T], [I], ou groupés : [S1, F2]).
  # Ils servent à la traçabilité interne (message_sources) et ne sont pas montrés au lecteur.
  SOURCE_LABEL = /(?:[SMCF]\d+|[RTI])/
  SOURCE_TAGS = /[ \t]*\[#{SOURCE_LABEL}(?:\s*[,;]\s*#{SOURCE_LABEL})*\]/
  EMPTY_PARENS = /[ \t]*\(\s*(?:(?:voir|cf\.?)\s*)?[\s,;]*\)/i

  # Attente d'une réponse, à la voix de la persona : « Jules Verne réfléchit… », « Le narrateur réfléchit… »,
  # « Passepartout réfléchit… ». Histoire alternative (sans persona) : le conteur du What If.
  # Premier mot d'un personnage (« Parler avec… ») : « Passepartout est en train d'écrire… ».
  def thinking_label(message)
    persona = message.persona.to_h
    who = case persona["kind"]
          when "author"
            author = message.chat.book.author
            author.unknown? ? "L'auteur" : author.full_name
          when "narrator", "character" then persona["label"]
          end
    who.present? ? "#{who} réfléchit…" : "Le conteur imagine la suite…"
    return "Le conteur imagine la suite…" if who.blank?
    # Mot de bienvenue d'un personnage (CharacterGreetingJob) : il « écrit » plutôt qu'il ne « réfléchit »
    persona["greeting"] ? "#{who} est en train d'écrire…" : "#{who} réfléchit…"
  end

  # Texte de la réponse tel que le lecteur le lit : sans les repères de sources.
  def reader_text(text)
    text.to_s.gsub(SOURCE_TAGS, "").gsub(EMPTY_PARENS, "")
  end

  def format_message(text)
    blocks = []
    paragraph = []
    quote = []
    list = nil

    flush_paragraph = lambda do
      blocks << %(<p>#{paragraph.join('<br>')}</p>) if paragraph.any?
      paragraph.clear
    end
    flush_quote = lambda do
      blocks << quote_block(quote) if quote.any?
      quote.clear
    end
    flush_list = lambda do
      if list
        items = list[:items].map { |item| "<li>#{item}</li>" }.join
        blocks << %(<#{list[:tag]}>#{items}</#{list[:tag]}>)
        list = nil
      end
    end

    text.to_s.each_line do |raw|
      line = raw.rstrip

      if line.strip.empty?
        flush_paragraph.call
        flush_list.call
        flush_quote.call
      elsif (match = line.match(/\A\s*>\s?(.*)\z/))
        flush_paragraph.call
        flush_list.call
        quote << inline_format(match[1], citations: false) # déjà présentée comme un extrait
      elsif (match = line.match(/\A\s*[-*•]\s+(.*)\z/))
        flush_paragraph.call
        flush_quote.call
        flush_list.call if list && list[:tag] != "ul"
        list ||= { tag: "ul", items: [] }
        list[:items] << inline_format(match[1])
      elsif (match = line.match(/\A\s*\d+[.)]\s+(.*)\z/))
        flush_paragraph.call
        flush_quote.call
        flush_list.call if list && list[:tag] != "ol"
        list ||= { tag: "ol", items: [] }
        list[:items] << inline_format(match[1])
      elsif (match = line.match(/\A\s*#+\s+(.*)\z/) || line.match(/\A\s*(Chapitre\s+\S+\s*[—–:-].*)\z/i))
        flush_paragraph.call
        flush_list.call
        flush_quote.call
        blocks << %(<h6 class="message-heading">#{inline_format(match[1])}</h6>)
      else
        flush_list.call
        flush_quote.call
        paragraph << inline_format(line.strip)
      end
    end
    flush_paragraph.call
    flush_list.call
    flush_quote.call

    sanitize(blocks.join, tags: ALLOWED_TAGS, attributes: %w[class])
  end

  private

  # Citation (> …) : extrait du livre, ou note quand elle commence par un libellé en gras
  # (« > **Ce qui a changé :** … », « > **Dans le vrai livre :** … » des histoires alternatives).
  def quote_block(lines)
    note = lines.first.match?(%r{\A<strong>[^<]{1,60}\s?:\s?</strong>})
    kind = note ? "message-quote--note" : "message-quote--excerpt"
    %(<blockquote class="message-quote #{kind}">#{lines.join('<br>')}</blockquote>)
  end

  # Citation dans une phrase : « … », “ … ” ou "…" (guillemets droits échappés en &quot;), sans traverser
  # de balise. Au moins trois mots : un nom entre guillemets (« Mongolia ») n'est pas une citation.
  INLINE_CITATION = /«[^«»<>]+?»|“[^“”<>]+?”|&quot;(?:(?!&quot;)[^<>])+?&quot;/
  CITATION_MIN_WORDS = 3

  # On échappe d'abord le HTML (sécurité), puis on transforme **gras**, *italique* et les citations
  def inline_format(line, citations: true)
    escaped = ERB::Util.html_escape(line).to_str
    escaped = escaped.gsub(/\*\*(.+?)\*\*/, '<strong>\1</strong>')
    escaped = escaped.gsub(/(?<![*\w])\*(?!\s)(.+?)(?<!\s)\*(?![*\w])/, '<em>\1</em>')
    return escaped unless citations

    escaped.gsub(INLINE_CITATION) do |citation|
      words = citation.gsub(/&quot;|[«»“”]/, " ").split.size
      words >= CITATION_MIN_WORDS ? %(<mark class="message-citation">#{citation}</mark>) : citation
    end
  end
end
