# Roman 2.0 : aides d'affichage du chat et choix de l'interlocuteur.
module ChatsHelper
  # En-tête du chat : qui répond (persona) et jusqu'où (marque-page).
  # nil si le livre n'a pas encore de graphe.
  # guard : l'anti-spoiler s'applique si la conversation l'active
  # et si un marque-page est défini.
  def chat_perspective(chat)
    graph = chat.book.active_graph_version
    return unless graph

    spoiler_guard_data(chat, graph).merge(
      perspective: Roman::Rag::Perspective.for(chat, graph),
      characters: Roman::Rag::PersonaCharacters.new(chat, graph).call
    )
  end

  # Anti-spoiler seul (chats/_spoiler_guard) : marque-page, chapitres, et s'il s'applique à cette conversation.
  # nil si le livre n'a pas encore de graphe.
  def spoiler_guard_data(chat, graph = chat.book.active_graph_version)
    return unless graph

    bookmark = Roman::Rag::Perspective.reading_limit_for(chat.user, chat.book)
    chapters = graph.corpus_version.chapters.leaves.in_story.pluck(:position, :title)
    {
      bookmark: bookmark,
      bookmark_title: chapters.to_h[bookmark].to_s.sub(/\AChapitre\s+/i, ""),
      guard: Roman::Rag::Perspective.guard_active?(chat) && !bookmark.nil?,
      chapters: chapters
    }
  end

  # En-tête du chat après un choix (persona, anti-spoiler, marque-page) ; histoire alternative : ses points de départ
  # aussi, qui suivent la limite de lecture tant qu'elle n'a pas commencé (Roman::WhatIf::Starters.refresh!).
  def perspective_streams(chat)
    streams = [turbo_stream.replace("chat_perspective", partial: "chats/perspective", locals: { chat: chat })]
    if chat.alternative? && !chat.messages.exists?
      streams << turbo_stream.replace("suggestions", partial: "chats/suggestions",
                                                     locals: { chat: chat, questions: chat.current_suggestions })
    end
    safe_join(streams)
  end

  # « Qu'est-ce qui change ? » dans une histoire alternative (chats/_what_if_perspective) : mêmes boutons que la persona
  WHAT_IF_OPTIONS = [
    { key: "evenement", icon: "fa-solid fa-bolt", summary: "un événement" },
    { key: "personnalite", icon: "fa-solid fa-user-pen", summary: "une personnalité" }
  ].freeze

  PERSONA_OPTIONS = [
    {
      kind: "author",
      label: "Auteur",
      icon: "fa-solid fa-feather-pointed",
      hint: "L'auteur parle de son œuvre, avec du recul"
    },
    {
      kind: "narrator",
      label: "Narrateur",
      icon: "fa-solid fa-book-open",
      hint: "Le narrateur voit toute l'histoire"
    }
  ].freeze
end
