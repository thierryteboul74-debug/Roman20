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

    EXPLORER_LABELS = {
      "entity_opened" => "Fiches ouvertes",
      "entity_expanded" => "Voisinages dépliés",
      "relation_opened" => "Relations ouvertes",
      "passage_opened" => "Passages ouverts",
      "chapters_viewed" => "Chapitres parcourus",
      "question_asked" => "Questions posées depuis l'Explorer"
    }.freeze

    Row = Struct.new(:user, :books, :chats, :what_ifs, :questions, :what_if_questions, :explorer_actions,
                     :active_days, :last_activity_at, :returned, keyword_init: true)
    Day = Struct.new(:date, :signups, :active_users, :questions, :explorer_actions, keyword_init: true)
    Funnel = Struct.new(:created, :with_book, :with_question, :returned, keyword_init: true)
    Totals = Struct.new(:accounts, :created, :active, :returning, :questions, :what_if_questions,
                        :explorer_actions, :ai_cost_usd, keyword_init: true)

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
        active: activity_relation.distinct.count("activities.user_id"),
        returning: returning_user_ids.size,
        questions: in_period(questions_scope.merge(Chat.discussions), "messages.created_at").count,
        what_if_questions: in_period(questions_scope.merge(Chat.alternatives), "messages.created_at").count,
        explorer_actions: in_period(ExplorationEvent.all).count,
        ai_cost_usd: in_period(AiSpendEntry.where(scope: "conversation")).sum(:actual_usd).to_f
      )
    end

    # Comptes créés sur la période : combien ont ajouté un livre, posé une question, sont revenus un autre jour
    def funnel
      ids = in_period(User.all).pluck(:id)
      Funnel.new(
        created: ids.size,
        with_book: UsersBook.where(user_id: ids).distinct.count(:user_id),
        with_question: questions_scope.where(chats: { user_id: ids }).distinct.count("chats.user_id"),
        returned: (returned_user_ids & ids).size
      )
    end

    # Activité jour par jour, du plus récent au plus ancien (au plus MAX_DAYS jours)
    def days
      first = [since ? since.in_time_zone(TIME_ZONE).to_date : first_day, local_today - (MAX_DAYS - 1)].max
      range = first..local_today
      signups = count_by_day(User.all, "users.created_at")
      questions = count_by_day(questions_scope, "messages.created_at")
      explorer = count_by_day(ExplorationEvent.all, "exploration_events.created_at")
      active = active_users_by_day
      range.to_a.reverse.map do |date|
        Day.new(date: date, signups: signups[date].to_i, active_users: active[date].to_i,
                questions: questions[date].to_i, explorer_actions: explorer[date].to_i)
      end
    end

    # Tous les comptes, les plus récents d'abord. Les compteurs portent sur la période ;
    # « bibliothèque » et « revenu » portent sur toute la vie du compte.
    def rows
      users = User.order(created_at: :desc).to_a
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

    # Fiche d'un compte : toute sa vie, sans période
    def self.user_sheet(user) = UserSheet.new(user)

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

    def local_date_sql(column) = "(#{column} AT TIME ZONE 'UTC' AT TIME ZONE '#{TIME_ZONE}')::date"

    def count_by_day(relation, column)
      in_period(relation, column).group(Arel.sql(local_date_sql(column))).count
    end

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
                       .pluck(Arel.sql("activities.user_id"), Arel.sql("COUNT(DISTINCT #{local_date_sql('activities.at')})"),
                              Arel.sql("MAX(activities.at)"))
                       .to_h { |id, days, last| [id, { days: days, last_at: last&.in_time_zone(TIME_ZONE) }] }
    end

    # Comptes actifs un autre jour que celui de leur inscription (toute leur vie)
    def returned_user_ids
      @returned_user_ids ||= self.class.returned_user_ids
    end

    # Comptes actifs sur la période un autre jour que celui de leur inscription
    def returning_user_ids
      activity_relation.joins("JOIN users ON users.id = activities.user_id")
                       .where("#{local_date_sql('activities.at')} <> #{local_date_sql('users.created_at')}")
                       .distinct.pluck(Arel.sql("activities.user_id"))
    end

    def self.returned_user_ids
      zone = ->(column) { "(#{column} AT TIME ZONE 'UTC' AT TIME ZONE '#{TIME_ZONE}')::date" }
      UsersBook.unscoped.from("(#{activity_sql}) AS activities")
               .joins("JOIN users ON users.id = activities.user_id")
               .where("#{zone.call('activities.at')} <> #{zone.call('users.created_at')}")
               .distinct.pluck(Arel.sql("activities.user_id"))
    end

    # Fiche d'un compte : synthèse, livres, conversations, Explorer, jours d'activité, chronologie
    class UserSheet
      Book = Struct.new(:book, :added_at, :questions, :explorer_actions, keyword_init: true)
      Conversation = Struct.new(:chat, :questions, :last_at, keyword_init: true)
      Event = Struct.new(:at, :icon, :text, :quote, :book_title, keyword_init: true)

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
                                  .group(Arel.sql("(activities.at AT TIME ZONE 'UTC' AT TIME ZONE '#{TIME_ZONE}')::date"))
                                  .count.sort_by(&:first).reverse
      end

      def last_activity_at = timeline.first&.at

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

      # Chronologie des actions, de la plus récente à la plus ancienne (au plus TIMELINE_LIMIT)
      def timeline
        @timeline ||= (book_events + chat_events + question_events + explorer_events)
                      .sort_by(&:at).reverse.first(TIMELINE_LIMIT)
      end

      private

      def chat_ids = @chat_ids ||= user.chats.ids
      def questions_scope = Message.joins(:chat).where(role: "user", chats: { user_id: user.id })
      def events_scope = ExplorationEvent.where(user_id: user.id)
      def local(time) = time&.in_time_zone(TIME_ZONE)

      def book_events
        user.users_books.includes(:book).order(created_at: :desc).limit(TIMELINE_LIMIT).map do |entry|
          Event.new(at: local(entry.created_at), icon: "fa-book", text: "a ajouté le livre à sa bibliothèque",
                    book_title: entry.book.title)
        end
      end

      def chat_events
        user.chats.includes(:book).order(created_at: :desc).limit(TIMELINE_LIMIT).map do |chat|
          Event.new(at: local(chat.created_at), icon: chat.alternative? ? "fa-code-branch" : "fa-comments",
                    text: chat.alternative? ? "a ouvert une histoire What If" : "a ouvert une conversation",
                    book_title: chat.book.title)
        end
      end

      def question_events
        from_explorer = events_scope.where(kind: "question_asked").where.not(message_id: nil).pluck(:message_id).to_set
        questions_scope.includes(chat: :book).order(created_at: :desc).limit(TIMELINE_LIMIT).map do |message|
          place = if message.chat.alternative? then "dans What If"
                  elsif from_explorer.include?(message.id) then "depuis l'Explorer"
                  else "dans le Chat"
                  end
          Event.new(at: local(message.created_at), icon: "fa-circle-question", text: "a posé une question #{place}",
                    quote: message.content, book_title: message.chat.book.title)
        end
      end

      # Les questions posées depuis l'Explorer figurent déjà parmi les questions (avec leur texte)
      def explorer_events
        events_scope.where.not(kind: "question_asked").includes(:book, :entity).order(created_at: :desc)
                    .limit(TIMELINE_LIMIT).map do |event|
          Event.new(at: local(event.created_at), icon: "fa-diagram-project", text: explorer_text(event),
                    book_title: event.book.title)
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
  end
end
