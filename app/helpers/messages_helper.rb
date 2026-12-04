# Mise en forme légère des réponses de l'IA (Markdown), sans gem :
# **gras**, *italique*, listes (- ou 1.), titres (# ou « Chapitre N — … »),
# citations (> …), paragraphes et retours à la ligne.
module MessagesHelper
  ALLOWED_TAGS = %w[p br strong em ul ol li h6 blockquote].freeze

  # Repères de sources du contexte RAG ([S2], [F1], [C12], [M3], [R], [T], [I], ou groupés : [S1, F2]).
  # Ils servent à la traçabilité interne (message_sources) et ne sont pas montrés au lecteur.
  SOURCE_LABEL = /(?:[SMCF]\d+|[RTI])/
  SOURCE_TAGS = /[ \t]*\[#{SOURCE_LABEL}(?:\s*[,;]\s*#{SOURCE_LABEL})*\]/
  EMPTY_PARENS = /[ \t]*\(\s*(?:(?:voir|cf\.?)\s*)?[\s,;]*\)/i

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
      blocks << %(<blockquote class="message-quote">#{quote.join('<br>')}</blockquote>) if quote.any?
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
        quote << inline_format(match[1])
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

  # On échappe d'abord le HTML (sécurité), puis on transforme **gras** et *italique*
  def inline_format(line)
    escaped = ERB::Util.html_escape(line).to_str
    escaped = escaped.gsub(/\*\*(.+?)\*\*/, '<strong>\1</strong>')
    escaped.gsub(/(?<![*\w])\*(?!\s)(.+?)(?<!\s)\*(?![*\w])/, '<em>\1</em>')
  end
end
