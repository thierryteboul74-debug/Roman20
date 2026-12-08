# Roman 2.0 : aides d'affichage du chat et choix de l'interlocuteur.
module ChatsHelper
  # En-tête du chat : qui répond (persona) et jusqu'où (marque-page).
  # nil si le livre n'a pas encore de graphe.
  # guard : l'anti-spoiler s'applique si la conversation l'active
  # et si un marque-page est défini.
  def chat_perspective(chat)
    graph = chat.book.active_graph_version
    return unless graph

    bookmark = Roman::Rag::Perspective.reading_limit_for(chat.user, chat.book)

    chapters = graph.corpus_version.chapters.leaves
                    .where.not(title: Chapter::PREAMBLE_TITLE)
                    .order(:position)
                    .pluck(:position, :title)

    {
      perspective: Roman::Rag::Perspective.for(chat, graph),
      characters: Roman::Rag::PersonaCharacters.new(chat, graph).call,
      bookmark: bookmark,
      bookmark_title: chapters.to_h[bookmark].to_s.sub(/\AChapitre\s+/i, ""),
      guard: Roman::Rag::Perspective.guard_active?(chat) && !bookmark.nil?,
      chapters: chapters
    }
  end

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
