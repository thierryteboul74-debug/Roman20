# Roman 2.0 : « Reprendre là où vous en étiez » sur l'accueil d'un univers (Mon univers).
# Rassemble, pour un lecteur et un livre, ses dernières activités tous modules confondus, chacune avec assez de
# contexte pour la reprendre : conversations (Chat), histoires alternatives (What If) et séances d'exploration
# du graphe (Explorer, à partir des gestes déjà enregistrés dans exploration_events).
# Aucune table ajoutée, aucun appel IA.
module Roman
  class UniverseActivity
    # Une activité à reprendre. kind : :chat, :what_if ou :explorer.
    #  title    : de quoi il s'agit (titre de la conversation, « Autour de Passepartout »…)
    #  details  : ce qui a été fait (« 12 messages », « 8 entités et 3 liens consultés »)
    #  preview  : le dernier échange, pour retrouver le fil (Chat, What If)
    #  label    : précision du module (type d'histoire alternative)
    #  chat     : la conversation à rouvrir (Chat, What If)
    #  started_at : début de la séance (Explorer sans conversation)
    Item = Struct.new(:kind, :title, :at, :details, :preview, :label, :chat, :started_at, keyword_init: true)

    EXPLORER_KINDS = %w[entity_opened entity_expanded relation_opened passage_opened].freeze
    SESSION_GAP = 30.minutes # au-delà, deux gestes appartiennent à deux séances d'exploration différentes
    EXPLORER_EVENTS = 300    # gestes récents examinés

    def initialize(user, book)
      @user = user
      @book = book
    end

    # Les dernières activités, de la plus récente à la plus ancienne
    def recent(limit: 5)
      chats = chat_items(limit)
      explorer_chats = chats.select { |item| item.kind == :explorer }
      sessions = explorer_items(limit).reject { |session| merge_session(session, explorer_chats) }
      (chats + sessions).sort_by(&:at).reverse.first(limit)
    end

    # L'entité la plus consultée par le lecteur, sinon le personnage le plus présent du roman (suggestion)
    def suggested_entity
      graph = @book.active_graph_version
      return unless graph

      favorite = ExplorationEvent.where(user: @user, book: @book, graph_version: graph, kind: %w[entity_opened entity_expanded])
                                 .where.not(entity_id: nil).group(:entity_id).order(Arel.sql("COUNT(*) DESC")).limit(1)
                                 .count.keys.first
      favorite ||= EntityMention.where(graph_version_id: graph.id,
                                       entity_id: graph.entities.where(entity_type: "character").select(:id))
                                .group(:entity_id).order(Arel.sql("COUNT(*) DESC")).limit(1).count.keys.first
      Entity.find_by(id: favorite)
    end

    private

    def chat_items(limit)
      chats = @user.chats.where(book: @book).where.associated(:messages).distinct
                   .order(updated_at: :desc).limit(limit).to_a
      counts = Message.where(chat: chats).group(:chat_id).count
      last_answers = Message.where(chat: chats, role: "assistant").where.not(content: [nil, ""])
                            .select("DISTINCT ON (chat_id) chat_id, content").order(:chat_id, id: :desc)
                            .to_h { |message| [message.chat_id, message.content] }

      chats.map do |chat|
        Item.new(kind: chat_kind(chat),
                 title: chat_title(chat),
                 at: chat.updated_at,
                 details: "#{counts.fetch(chat.id, 0)} #{counts.fetch(chat.id, 0) > 1 ? 'messages' : 'message'}",
                 preview: excerpt(last_answers[chat.id]),
                 label: chat.alteration_label,
                 chat: chat)
      end
    end

    def chat_kind(chat)
      return :what_if if chat.alternative?

      chat.explorer? ? :explorer : :chat
    end

    # Une séance d'exploration pendant laquelle une conversation de l'Explorer était active : une seule activité,
    # la conversation (qui rouvre la carte avec ses messages), enrichie de ce qui a été consulté.
    def merge_session(session, explorer_chats)
      chat = explorer_chats.find { |item| session.started_at - SESSION_GAP <= item.at && item.at <= session.at + SESSION_GAP }
      return false unless chat

      chat.details = "#{chat.details} · #{session.details}" unless chat.details.include?(" · ")
      chat.at = [chat.at, session.at].max
      true
    end

    def chat_title(chat)
      return chat.title unless chat.untitled?

      chat.messages.where(role: "user").order(:id).first&.content.to_s.truncate(80).presence || Chat::DEFAULT_TITLE
    end

    # Texte brut (sans Markdown) des premiers mots du dernier échange
    def excerpt(text)
      return if text.blank?

      text.gsub(/[*_#>`\[\]]/, "").squish.truncate(140, separator: " ")
    end

    # Gestes d'exploration regroupés en séances : une séance = une activité « Explorer »
    def explorer_items(limit)
      events = ExplorationEvent.where(user: @user, book: @book, kind: EXPLORER_KINDS)
                               .order(created_at: :desc).limit(EXPLORER_EVENTS).to_a.reverse
      sessions = events.slice_when { |a, b| b.created_at - a.created_at > SESSION_GAP }.to_a.last(limit)
      names = Entity.where(id: events.filter_map(&:entity_id).uniq).pluck(:id, :name).to_h

      sessions.filter_map { |session| explorer_item(session, names) }
    end

    def explorer_item(session, names)
      entity_ids = session.filter_map(&:entity_id)
      relations = session.filter_map(&:relation_id).uniq.size
      return if entity_ids.empty? && relations.zero?

      main = entity_ids.tally.max_by { |_, count| count }&.first
      Item.new(kind: :explorer,
               title: main && names[main] ? "Autour de #{names[main]}" : "Exploration de l'univers",
               at: session.last.created_at,
               started_at: session.first.created_at,
               details: explorer_details(entity_ids.uniq.size, relations))
    end

    def explorer_details(entities, relations)
      parts = []
      parts << "#{entities} #{entities > 1 ? 'entités' : 'entité'}" if entities.positive?
      parts << "#{relations} #{relations > 1 ? 'liens' : 'lien'}" if relations.positive?
      # Accord : « 3 entités consultées », « 1 lien consulté », « 8 entités et 3 liens consultés »
      verb = relations.positive? ? "consulté" : "consultée"
      "#{parts.join(' et ')} #{verb}#{'s' if entities + relations > 1}"
    end
  end
end
