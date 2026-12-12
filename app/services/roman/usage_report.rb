# Suivi de l'activité des comptes (page Suivi, administrateurs seulement) — lecture seule, aucune table dédiée.
#
# L'activité d'un compte se lit dans les traces que l'application garde déjà : livres ajoutés à la bibliothèque
# (users_books), conversations ouvertes (chats), questions posées au Chat et au What If (messages « user »),
# gestes dans l'Explorer (exploration_events). Les connexions et les simples visites ne sont pas enregistrées :
# un compte qui regarde sans agir n'apparaît pas ici.
#
# Exception assumée au caractère personnel des explorations (ExplorationEvent) : cette page sert à l'administrateur
# à comprendre l'usage réel de l'application, et elle lui est strictement réservée (MonitoringPolicy).
#
# Les jours sont comptés à l'heure de Paris (les dates sont stockées en UTC).
module Roman
  class UsageReport
    TIME_ZONE = "Europe/Paris".freeze
    PERIODS = { "7" => 7, "30" => 30, "all" => nil }.freeze # nombre de jours, nil : depuis le début
    DEFAULT_PERIOD = "30".freeze
    MAX_DAYS = 60 # activité jour par jour : au plus les 60 derniers jours
    TIMELINE_LIMIT = 150
    LIST_LIMIT = 200 # listes de questions

    EXPLORER_LABELS = {
      "entity_opened" => "Fiches ouvertes",
      "entity_expanded" => "Voisinages dépliés",
      "relation_opened" => "Relations ouvertes",
      "passage_opened" => "Passages ouverts",
      "chapters_viewed" => "Chapitres parcourus",
      "question_asked" => "Questions posées depuis l'Explorer"
    }.freeze

    # Filtres de la liste des comptes (onglet Comptes), avec leur libellé
    ACCOUNT_FILTERS = {
      "all" => "Tous les comptes",
      "created" => "Créés sur la période",
      "active" => "Actifs sur la période",
      "returning" => "Revenus sur la période",
      "inactive" => "Sans action sur la période",
      "created_with_book" => "Créés sur la période, ont ajouté un livre",
      "created_with_question" => "Créés sur la période, ont posé une question",
      "created_returned" => "Créés sur la période, sont revenus un autre jour"
    }.freeze

    MODULES = { "chat" => "Chat", "what_if" => "What If" }.freeze

    Row = Struct.new(:user, :books, :chats, :what_ifs, :questions, :what_if_questions, :explorer_actions,
                     :active_days, :last_activity_at, :returned, keyword_init: true)
    Day = Struct.new(:date, :signups, :active_users, :questions, :explorer_actions, keyword_init: true)
    Funnel = Struct.new(:created, :with_book, :with_question, :returned, keyword_init: true)
    Totals = Struct.new(:accounts, :created, :active, :returning, :questions, :what_if_questions,
                        :explorer_actions, :ai_cost_usd, keyword_init: true)
    BookUsage = Struct.new(:book, :readers, :active_readers, :questions, :what_if_questions, :explorer_actions,
                           keyword_init: true)

    attr_reader :period

    def initialize(period: DEFAULT_PERIOD, now: Time.current)
      @period = PERIODS.key?(period.to_s) ? period.to_s : DEFAULT_PERIOD
      @now = now
      days = PERIODS[@period]
      @since = days && (local_today - (days - 1)).in_time_zone(TIME_ZONE).beginning_of_day.utc
    end

    # Début de la période (UTC), nil : depuis le début
    attr_reader :since

    def totals
      @totals ||= Totals.new(
        accounts: User.count,
        created: in_period(User.all).count,
        active: active_user_ids.size,
        returning: returning_user_ids.size,
        questions: in_period(questions_scope.merge(Chat.discussions), "messages.created_at").count,
        what_if_questions: in_period(questions_scope.merge(Chat.alternatives), "messages.created_at").count,
        explorer_actions: in_period(ExplorationEvent.all).count,
        ai_cost_usd: in_period(AiSpendEntry.where(scope: "conversation")).sum(:actual_usd).to_f
      )
    end

    # Comptes créés sur la période : combien ont ajouté un livre, posé une question, sont revenus un autre jour
    def funnel
      @funnel ||= Funnel.new(created: created_ids.size, with_book: created_with_book_ids.size,
                             with_question: created_with_question_ids.size,
                             returned: (returned_user_ids & created_ids).size)
    end

    # Activité jour par jour, du plus récent au plus ancien (au plus MAX_DAYS jours)
    def days
      @days ||= begin
        first = [since ? since.in_time_zone(TIME_ZONE).to_date : first_day, local_today - (MAX_DAYS - 1)].max
        signups = count_by_day(User.all, "users.created_at")
        questions = count_by_day(questions_scope, "messages.created_at")
        explorer = count_by_day(ExplorationEvent.all, "exploration_events.created_at")
        active = active_users_by_day
        (first..local_today).to_a.reverse.map do |date|
          Day.new(date: date, signups: signups[date].to_i, active_users: active[date].to_i,
                  questions: questions[date].to_i, explorer_actions: explorer[date].to_i)
        end
      end
    end

    # Comptes, les plus récents d'abord, selon un filtre (ACCOUNT_FILTERS). Les compteurs portent sur la période ;
    # « bibliothèque » et « revenu » portent sur toute la vie du compte.
    def rows(filter = "all")
      ids = account_ids(filter)
      users = User.order(created_at: :desc)
      users = users.where(id: ids) if ids
      users = users.to_a
      books = UsersBook.group(:user_id).count
      chats = in_period(Chat.all).group(:user_id, :mode).count
      questions = in_period(questions_scope, "messages.created_at").group("chats.user_id", "chats.mode").count
      explorer = in_period(ExplorationEvent.all).group(:user_id).count
      activity = activity_stats
      returned = returned_user_ids.to_set

      users.map do |user|
        stats = activity[user.id] || {}
        Row.new(user: user, books: books[user.id].to_i,
                chats: chats[[user.id, "discussion"]].to_i, what_ifs: chats[[user.id, "alternative"]].to_i,
                questions: questions[[user.id, "discussion"]].to_i,
                what_if_questions: questions[[user.id, "alternative"]].to_i,
                explorer_actions: explorer[user.id].to_i, active_days: stats[:days].to_i,
                last_activity_at: stats[:last_at], returned: returned.include?(user.id))
      end
    end

    # Questions posées sur la période (Chat et What If), les plus récentes d'abord
    def questions(module_key: nil, book_id: nil, limit: LIST_LIMIT)
      scope = in_period(questions_scope, "messages.created_at").includes(chat: %i[book user]).order(created_at: :desc)
      scope = scope.merge(Chat.discussions) if module_key == "chat"
      scope = scope.merge(Chat.alternatives) if module_key == "what_if"
      scope = scope.where(chats: { book_id: book_id }) if book_id.present?
      scope.limit(limit).to_a
    end

    # Usage des livres sur la période : lecteurs, questions, gestes dans l'Explorer
    def books
      readers = UsersBook.group(:book_id).count
      questions = in_period(questions_scope, "messages.created_at").group("chats.book_id", "chats.mode").count
      explorer = in_period(ExplorationEvent.all).group(:book_id).count
      active = UsersBook.unscoped.from("(#{book_activity_sql}) AS activities")
                        .then { |r| since ? r.where("activities.at >= ?", since) : r }
                        .group("activities.book_id").distinct.count("activities.user_id")
      ::Book.where(id: readers.keys).includes(:author).map do |book|
        BookUsage.new(book: book, readers: readers[book.id].to_i, active_readers: active[book.id].to_i,
                      questions: questions[[book.id, "discussion"]].to_i,
                      what_if_questions: questions[[book.id, "alternative"]].to_i,
                      explorer_actions: explorer[book.id].to_i)
      end.sort_by { |usage| [-(usage.questions + usage.what_if_questions + usage.explorer_actions), usage.book.title] }
    end

    # Explorer sur la période : gestes par type, fiches et comptes les plus actifs
    def explorer_breakdown
      counts = in_period(ExplorationEvent.all).group(:kind).count
      EXPLORER_LABELS.filter_map { |kind, label| [label, counts[kind]] if counts[kind].to_i.positive? }
    end

    def top_entities(limit = 12)
      in_period(ExplorationEvent.where(kind: %w[entity_opened entity_expanded]).where.not(entity_id: nil))
        .joins(:entity, :book).group("entities.name", "books.title")
        .order(Arel.sql("COUNT(*) DESC")).limit(limit).count.to_a
    end

    def top_explorers(limit = 10)
      counts = in_period(ExplorationEvent.all).group(:user_id).order(Arel.sql("COUNT(*) DESC")).limit(limit).count
      users = User.where(id: counts.keys).index_by(&:id)
      counts.map { |id, count| [users[id], count] }
    end

    # Toutes les actions d'un jour (heure de Paris), tous comptes confondus
    def day_timeline(date) = Timeline.new(day: date, limit: 400).events

    def self.user_sheet(user) = UserSheet.new(user)

    # (user_id, at) de chaque action d'un compte, sur toute sa vie
    def self.activity_sql
      <<~SQL.squish
        SELECT user_id, created_at AS at FROM users_books
        UNION ALL SELECT user_id, created_at FROM chats
        UNION ALL SELECT chats.user_id, messages.created_at FROM messages
                  JOIN chats ON chats.id = messages.chat_id WHERE messages.role = 'user'
        UNION ALL SELECT user_id, created_at FROM exploration_events
      SQL
    end

    def self.local_date_sql(column) = "(#{column} AT TIME ZONE 'UTC' AT TIME ZONE '#{TIME_ZONE}')::date"

    # Comptes actifs un autre jour que celui de leur inscription (toute leur vie)
    def self.returned_user_ids
      UsersBook.unscoped.from("(#{activity_sql}) AS activities")
               .joins("JOIN users ON users.id = activities.user_id")
               .where("#{local_date_sql('activities.at')} <> #{local_date_sql('users.created_at')}")
               .distinct.pluck(Arel.sql("activities.user_id"))
    end

    # Bornes UTC d'un jour à l'heure de Paris
    def self.day_range(date)
      start = date.in_time_zone(TIME_ZONE).beginning_of_day
      start.utc...(start + 1.day).utc
    end

    private

    def local_today = @now.in_time_zone(TIME_ZONE).to_date

    def first_day
      first = User.minimum(:created_at)
      first ? first.in_time_zone(TIME_ZONE).to_date : local_today
    end

    def in_period(relation, column = "#{relation.table_name}.created_at")
      since ? relation.where("#{column} >= ?", since) : relation
    end

    def questions_scope = Message.joins(:chat).where(role: "user")

    def local_date_sql(column) = self.class.local_date_sql(column)

    def count_by_day(relation, column)
      in_period(relation, column).group(Arel.sql(local_date_sql(column))).count
    end

    # (book_id, user_id, at) des actions liées à un livre
    def book_activity_sql
      <<~SQL.squish
        SELECT book_id, user_id, created_at AS at FROM users_books
        UNION ALL SELECT chats.book_id, chats.user_id, messages.created_at FROM messages
                  JOIN chats ON chats.id = messages.chat_id WHERE messages.role = 'user'
        UNION ALL SELECT book_id, user_id, created_at FROM exploration_events
      SQL
    end

    def activity_relation
      relation = UsersBook.unscoped.from("(#{self.class.activity_sql}) AS activities")
      since ? relation.where("activities.at >= ?", since) : relation
    end

    def active_users_by_day
      activity_relation.group(Arel.sql(local_date_sql("activities.at"))).distinct.count("activities.user_id")
    end

    # Par compte, sur la période : jours d'activité distincts et dernière action
    def activity_stats
      activity_relation.group("activities.user_id")
                       .pluck(Arel.sql("activities.user_id"),
                              Arel.sql("COUNT(DISTINCT #{local_date_sql('activities.at')})"),
                              Arel.sql("MAX(activities.at)"))
                       .to_h { |id, days, last| [id, { days: days, last_at: last&.in_time_zone(TIME_ZONE) }] }
    end

    def active_user_ids = @active_user_ids ||= activity_relation.distinct.pluck(Arel.sql("activities.user_id"))
    def returned_user_ids = @returned_user_ids ||= self.class.returned_user_ids
    def created_ids = @created_ids ||= in_period(User.all).pluck(:id)
    def created_with_book_ids = @created_with_book_ids ||= UsersBook.where(user_id: created_ids).distinct.pluck(:user_id)

    def created_with_question_ids
      @created_with_question_ids ||= questions_scope.where(chats: { user_id: created_ids }).distinct.pluck("chats.user_id")
    end

    # Comptes actifs sur la période un autre jour que celui de leur inscription
    def returning_user_ids
      @returning_user_ids ||=
        activity_relation.joins("JOIN users ON users.id = activities.user_id")
                         .where("#{local_date_sql('activities.at')} <> #{local_date_sql('users.created_at')}")
                         .distinct.pluck(Arel.sql("activities.user_id"))
    end

    # Ids des comptes d'un filtre ; nil : tous les comptes
    def account_ids(filter)
      case filter
      when "created" then created_ids
      when "active" then active_user_ids
      when "returning" then returning_user_ids
      when "inactive" then User.where.not(id: active_user_ids).pluck(:id)
      when "created_with_book" then created_with_book_ids
      when "created_with_question" then created_with_question_ids
      when "created_returned" then returned_user_ids & created_ids
      end
    end

    # Chronologie d'actions, de la plus récente à la plus ancienne : d'un compte (user), d'un jour (day, heure de
    # Paris), éventuellement restreinte à un module, un livre ou une conversation.
    class Timeline
      Event = Struct.new(:at, :icon, :text, :quote, :book_title, :user, :module_key, keyword_init: true)
      MODULE_FILTERS = { "chat" => "Chat", "what_if" => "What If", "explorer" => "Explorer",
                         "library" => "Bibliothèque" }.freeze

      def initialize(user: nil, day: nil, module_key: nil, book_id: nil, chat_id: nil, limit: TIMELINE_LIMIT)
        @user = user
        @range = day && UsageReport.day_range(day)
        @module_key = MODULE_FILTERS.key?(module_key) ? module_key : nil
        @book_id = book_id.presence
        @chat_id = chat_id.presence
        @limit = limit
      end

      def events
        @events ||= begin
          sources = []
          sources += account_events unless @module_key || @book_id || @chat_id
          sources += book_events if wants?("library") && !@chat_id
          sources += chat_events if wants?("chat") || wants?("what_if")
          sources += question_events if wants?("chat") || wants?("what_if")
          sources += explorer_events if wants?("explorer") && !@chat_id
          sources.sort_by(&:at).reverse.first(@limit)
        end
      end

      private

      def wants?(key) = @module_key.nil? || @module_key == key

      def local(time) = time&.in_time_zone(TIME_ZONE)

      def scoped(relation, column)
        relation = relation.where(column.sub(/\.created_at\z/, ".user_id") => @user.id) if @user
        relation = relation.where(column => @range) if @range
        relation.order(column => :desc).limit(@limit)
      end

      # Inscription : dans la chronologie d'un compte ou d'un jour, sans filtre de module, de livre ni de conversation
      def account_events
        users = @user ? [@user] : (@range ? User.where(created_at: @range).to_a : [])
        users = users.select { |user| @range.cover?(user.created_at) } if @range
        users.map do |user|
          Event.new(at: local(user.created_at), icon: "fa-user-plus", text: "a créé son compte", user: user)
        end
      end

      def book_events
        relation = UsersBook.includes(:book, :user)
        relation = relation.where(book_id: @book_id) if @book_id
        scoped(relation, "users_books.created_at").map do |entry|
          Event.new(at: local(entry.created_at), icon: "fa-book", text: "a ajouté le livre à sa bibliothèque",
                    book_title: entry.book.title, user: entry.user, module_key: "library")
        end
      end

      def chat_relation(relation)
        relation = relation.merge(Chat.discussions) if @module_key == "chat"
        relation = relation.merge(Chat.alternatives) if @module_key == "what_if"
        relation = relation.where(chats: { book_id: @book_id }) if @book_id
        relation = relation.where(chats: { id: @chat_id }) if @chat_id
        relation
      end

      def chat_events
        scoped(chat_relation(Chat.includes(:book, :user)), "chats.created_at").map do |chat|
          Event.new(at: local(chat.created_at), icon: chat.alternative? ? "fa-code-branch" : "fa-comments",
                    text: chat.alternative? ? "a ouvert une histoire What If" : "a ouvert une conversation",
                    book_title: chat.book.title, user: chat.user, module_key: chat.alternative? ? "what_if" : "chat")
        end
      end

      def question_events
        relation = chat_relation(Message.joins(:chat).where(role: "user").includes(chat: %i[book user]))
        relation = relation.where(chats: { user_id: @user.id }) if @user
        relation = relation.where(messages: { created_at: @range }) if @range
        messages = relation.order(created_at: :desc).limit(@limit).to_a
        from_explorer = ExplorationEvent.where(kind: "question_asked", message_id: messages.map(&:id))
                                        .pluck(:message_id).to_set
        messages.map do |message|
          place = if message.chat.alternative? then "dans What If"
                  elsif from_explorer.include?(message.id) then "depuis l'Explorer"
                  else "dans le Chat"
                  end
          Event.new(at: local(message.created_at), icon: "fa-circle-question", text: "a posé une question #{place}",
                    quote: message.content, book_title: message.chat.book.title, user: message.chat.user,
                    module_key: message.chat.alternative? ? "what_if" : "chat")
        end
      end

      # Les questions posées depuis l'Explorer figurent déjà parmi les questions (avec leur texte)
      def explorer_events
        relation = ExplorationEvent.where.not(kind: "question_asked").includes(:book, :entity, :user)
        relation = relation.where(book_id: @book_id) if @book_id
        scoped(relation, "exploration_events.created_at").map do |event|
          Event.new(at: local(event.created_at), icon: "fa-diagram-project", text: explorer_text(event),
                    book_title: event.book.title, user: event.user, module_key: "explorer")
        end
      end

      def explorer_text(event)
        case event.kind
        when "entity_opened" then "a ouvert la fiche « #{event.entity&.name || '?'} » dans l'Explorer"
        when "entity_expanded" then "a déplié le voisinage de « #{event.entity&.name || '?'} » dans l'Explorer"
        when "relation_opened" then "a ouvert une relation dans l'Explorer"
        when "passage_opened" then "a ouvert un passage dans l'Explorer"
        when "chapters_viewed" then "a parcouru les chapitres #{[event.chapter_from, event.chapter_to].compact.uniq.join(' à ')} dans l'Explorer"
        else "a agi dans l'Explorer"
        end
      end
    end

    # Fiche d'un compte : synthèse, livres, conversations, Explorer, jours d'activité, chronologie
    class UserSheet
      Book = Struct.new(:book, :added_at, :questions, :explorer_actions, keyword_init: true)
      Conversation = Struct.new(:chat, :questions, :last_at, keyword_init: true)

      attr_reader :user

      def initialize(user)
        @user = user
      end

      def questions = questions_scope.merge(Chat.discussions).count
      def what_if_questions = questions_scope.merge(Chat.alternatives).count
      def explorer_actions = events_scope.count
      def returned? = UsageReport.returned_user_ids.include?(user.id)
      def ai_cost_usd = AiSpendEntry.where(scope: "conversation", chat_id: chat_ids).sum(:actual_usd).to_f

      # Retours du lecteur sur les réponses (👍 / 👎)
      def feedback
        counts = AnswerRecordUse.where(chat_id: chat_ids).where.not(feedback: nil).group(:feedback).count
        { up: counts[1].to_i, down: counts[-1].to_i }
      end

      # Jours où le compte a agi, du plus récent au plus ancien, avec le nombre d'actions
      def active_days
        @active_days ||= UsersBook.unscoped.from("(#{UsageReport.activity_sql}) AS activities")
                                  .where("activities.user_id = ?", user.id)
                                  .group(Arel.sql(UsageReport.local_date_sql("activities.at")))
                                  .count.sort_by(&:first).reverse
      end

      def last_activity_at
        last = UsersBook.unscoped.from("(#{UsageReport.activity_sql}) AS activities")
                        .where("activities.user_id = ?", user.id).maximum("activities.at")
        last&.in_time_zone(TIME_ZONE)
      end

      def books
        questions = questions_scope.group("chats.book_id").count
        explorer = events_scope.group(:book_id).count
        user.users_books.includes(book: :author).order(created_at: :desc).map do |entry|
          Book.new(book: entry.book, added_at: local(entry.created_at),
                   questions: questions[entry.book_id].to_i, explorer_actions: explorer[entry.book_id].to_i)
        end
      end

      def conversations
        stats = questions_scope.group("chats.id")
                               .pluck(Arel.sql("chats.id"), Arel.sql("COUNT(*)"), Arel.sql("MAX(messages.created_at)"))
                               .to_h { |id, count, last| [id, [count, last]] }
        user.chats.includes(:book).order(updated_at: :desc).map do |chat|
          count, last = stats[chat.id]
          Conversation.new(chat: chat, questions: count.to_i, last_at: local(last || chat.created_at))
        end
      end

      # Gestes dans l'Explorer par type, dans l'ordre des libellés
      def explorer_breakdown
        counts = events_scope.group(:kind).count
        EXPLORER_LABELS.filter_map { |kind, label| [label, counts[kind]] if counts[kind].to_i.positive? }
      end

      # Fiches les plus consultées dans l'Explorer
      def top_entities(limit = 8)
        events_scope.where(kind: %w[entity_opened entity_expanded]).where.not(entity_id: nil)
                    .joins(:entity).group("entities.name").order(Arel.sql("COUNT(*) DESC")).limit(limit).count.to_a
      end

      # Chronologie du compte, filtrable par jour, module, livre ou conversation
      def timeline(**filters) = Timeline.new(user: user, **filters).events

      private

      def chat_ids = @chat_ids ||= user.chats.ids
      def questions_scope = Message.joins(:chat).where(role: "user", chats: { user_id: user.id })
      def events_scope = ExplorationEvent.where(user_id: user.id)
      def local(time) = time&.in_time_zone(TIME_ZONE)
    end
  end
end
