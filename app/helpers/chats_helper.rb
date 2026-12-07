# Aides d'affichage pour la colonne « Mes conversations » de la page du chat
module ChatsHelper
  PERIODS = ["Aujourd'hui", "Cette semaine", "Plus ancien"].freeze

  # Regroupe les conversations par période d'activité, dans l'ordre Aujourd'hui → Plus ancien
  def chats_by_period(chats)
    groups = chats.group_by { |chat| chat_period(chat) }
    PERIODS.filter_map { |period| [period, groups[period]] if groups[period] }
  end

  def chat_period(chat)
    if chat.updated_at.to_date == Date.current
      "Aujourd'hui"
    elsif chat.updated_at >= 7.days.ago
      "Cette semaine"
    else
      "Plus ancien"
    end
  end

  # Aperçu : la dernière question posée dans la conversation
  def chat_preview(chat)
    chat.messages.where(role: "user").order(:id).last&.content.to_s.truncate(60)
  end

  # En-tête du chat : qui répond (persona) et jusqu'où (marque-page). nil si le livre n'a pas encore de graphe.
  #  guard : l'anti-spoiler s'applique (activé pour la conversation ET marque-page défini)
  def chat_perspective(chat)
    graph = chat.book.active_graph_version
    return unless graph

    bookmark = Roman::Rag::Perspective.reading_limit_for(chat.user, chat.book)
    chapters = graph.corpus_version.chapters.leaves.where.not(title: Chapter::PREAMBLE_TITLE).order(:position).pluck(:position, :title)
    { perspective: Roman::Rag::Perspective.for(chat, graph),
      characters: Roman::Rag::PersonaCharacters.new(chat, graph).call,
      bookmark: bookmark, bookmark_title: chapters.to_h[bookmark].to_s.sub(/\AChapitre\s+/i, ""),
      guard: Roman::Rag::Perspective.guard_active?(chat) && !bookmark.nil?, chapters: chapters }
  end

  PERSONA_OPTIONS = [
    { kind: "author", label: "Auteur", icon: "fa-solid fa-feather-pointed", hint: "L'auteur parle de son œuvre, avec du recul" },
    { kind: "narrator", label: "Narrateur", icon: "fa-solid fa-book-open", hint: "Le narrateur voit toute l'histoire" }
  ].freeze

  def sidebar_title(chat)
    chat.untitled? ? Chat::DEFAULT_TITLE : chat.title
  end
end
