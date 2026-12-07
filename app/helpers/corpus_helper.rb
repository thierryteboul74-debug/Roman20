# Roman 2.0 : affichage des chapitres, des résumés et des passages d'un livre.
module CorpusHelper
  # « I » devient « Chapitre I » ; un titre déjà complet (« Début de l'œuvre ») est laissé tel quel.
  def chapter_heading(chapter)
    return "Hors chapitre" unless chapter

    chapter.title.match?(/\A([IVXLCDM]+|\d+)\z/i) ? "Chapitre #{chapter.title}" : chapter.title
  end

  # Libellé de citation, identique à celui des réponses du chat RAG : [R] synopsis, [C12] chapitre, [M30] épisode.
  def summary_label(summary)
    case summary.level
    when "book" then "R"
    when "chapter" then "C#{summary.position}"
    when "macro" then "M#{summary.chunk.position}"
    end
  end

  def summary_heading(summary)
    case summary.level
    when "book" then "Synopsis du roman"
    when "chapter" then "Résumé : #{chapter_heading(summary.chapter)}"
    when "macro" then "Épisode : #{chapter_heading(summary.chunk.chapter)}"
    end
  end

  # « p. 12–14 », « p. 12 », ou nil si les pages sont inconnues.
  def passage_pages(chunk)
    pages = [chunk.page_start, chunk.page_end].compact.uniq
    "p. #{pages.join('–')}" if pages.any?
  end

  # Texte du passage, avec la citation exacte entourée de <mark> si elle s'y trouve.
  def highlight_quote(text, quote)
    return text if quote.blank? || text.exclude?(quote)

    before, _, after = text.partition(quote)
    safe_join([before, tag.mark(quote), after])
  end

  # Lien qui s'ouvre dans le tiroir des sources (shared/_source_drawer), sans quitter la page.
  def link_to_source(name = nil, path = nil, **, &)
    return link_to(name, **, data: { turbo_frame: "source_drawer" }, &) if block_given? # name = chemin

    link_to name, path, **, data: { turbo_frame: "source_drawer" }
  end
end
