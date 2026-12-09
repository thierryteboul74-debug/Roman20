# Mon univers : libellés des activités à reprendre (accueil d'un livre).
module UniverseHelper
  MONTHS = %w[janvier février mars avril mai juin juillet août septembre octobre novembre décembre].freeze

  ACTIVITY_KINDS = {
    chat: { label: "Chat", icon: "fa-regular fa-comments" },
    explorer: { label: "Explorer", icon: "fa-solid fa-earth-americas" },
    what_if: { label: "What If", icon: "fa-solid fa-wand-magic-sparkles" }
  }.freeze

  # « Aujourd'hui », « Hier », « Il y a 3 jours », « Il y a 2 semaines », sinon « 12 mars »
  def relative_day(time)
    days = (Date.current - time.to_date).to_i
    case days
    when 0 then "Aujourd'hui"
    when 1 then "Hier"
    when 2..6 then "Il y a #{days} jours"
    when 7..27 then "Il y a #{days / 7} semaine#{'s' if days >= 14}"
    else
      date = "#{time.day} #{MONTHS[time.month - 1]}"
      time.year == Date.current.year ? date : "#{date} #{time.year}"
    end
  end

  def activity_kind(item) = ACTIVITY_KINDS.fetch(item.kind)

  # Où reprendre l'activité : la conversation elle-même, ou le graphe pour une exploration
  def activity_path(book, item, can_explore:)
    if item.kind == :explorer
      return book_graph_path(book, chat: item.chat&.id) if can_explore
      return book_chat_path(book, item.chat) if item.chat # Explorer fermé : la conversation reste lisible
      return
    end
    book_chat_path(book, item.chat) if item.chat
  end

  # Rubrique de l'univers ouverte (entrée active de la navigation) : :home, :chat, :explorer, :what_if ou nil
  def universe_section
    case controller_name
    when "books" then :home if action_name == "universe"
    when "graphs", "entities", "explorations" then :explorer
    when "what_ifs" then :what_if
    when "chats"
      if action_name == "new" || @chat&.alternative? || (action_name == "index" && params[:mode] == "alternative")
        :what_if
      else
        :chat
      end
    end
  end
end
