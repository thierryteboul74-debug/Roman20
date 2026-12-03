# Roman 2.0 : affichage des réponses du chat RAG.
module RagChatsHelper
  LABEL = /(?:[SCMF]\d+|R|T|I)/
  CITATION = /\[(#{LABEL}(?:\s*,\s*#{LABEL})*)\]/

  PROFILES = {
    "local" => "question factuelle", "causal" => "pourquoi / comment",
    "interpretive" => "interprétation", "global" => "tout le récit"
  }.freeze
  ASSERTIONS = { "explicit" => "écrit dans le texte", "inferred" => "déduit du texte",
                 "interpreted" => "interprété" }.freeze

  # Réponse mise en forme (Markdown déjà assaini par format_message), où [S2] ou [C12, M30] deviennent des liens
  # vers le tiroir des sources.
  def rag_answer_html(book, turn)
    html = format_message(turn.answer.content).to_str.gsub(CITATION) do
      safe_join(Regexp.last_match(1).split(",").map { |label| citation_link(book, turn, label.strip) }, " ")
    end
    html.html_safe
  end

  def citation_link(book, turn, label)
    path = citation_path(book, turn, label)
    return tag.span(label, class: "citation citation--missing", title: "Source non transmise") unless path

    link_to_source label, path, class: "citation citation--#{label.first}"
  end

  def citation_path(book, turn, label)
    case label
    when "T" then timeline_book_rag_answer_path(book, turn.answer) if turn.timeline.any?
    when "I" then itinerary_book_rag_answer_path(book, turn.answer) if turn.itinerary.any?
    else
      source = turn.source(label)
      return unless source

      case label.first
      when "S" then book_passage_path(book, source["chunk_id"])
      when "F" then book_fact_path(book, source["relation_id"])
      else book_summary_path(book, source["id"])
      end
    end
  end

  # « Réponse conservée » : déjà calculée pour ce livre, resservie sans nouvel appel au modèle.
  def reused_answer_title(use)
    how = use.match_level == "exact" ? "même question" : "question équivalente"
    "#{how}, calculée le #{use.answer_record.created_at.strftime('%d/%m/%Y')}"
  end

  def ai_budget_text
    budget = AiBudget.current
    "Budget IA : #{format('%.3f', budget.spent_usd)} $ sur #{format('%g', budget.cap_usd)} $"
  end
end
