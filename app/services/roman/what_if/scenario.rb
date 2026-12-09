# Roman 2.0, What If : un scénario = une conversation alternative (Chat, mode « alternative ») dont
# chats.setup["what_if"] garde la divergence et son analyse. Aucune table dédiée (première version, sans migration) :
# la conversation est déjà enregistrée, retrouvée dans l'historique et reprenable.
#   setup["what_if"] = { "event_key", "event_title", "divergence", "status" (pending | ready | failed),
#                        "analysis" (Roman::WhatIf::Consequences), "hypothesis" (index choisi) }
module Roman
  module WhatIf
    class Scenario
      KEY = "what_if".freeze

      attr_reader :chat

      def self.for_book(user, book)
        user.chats.alternatives.where(book: book).where("setup ? :key", key: KEY).order(updated_at: :desc)
            .map { |chat| new(chat) }
      end

      def self.start!(user:, book:, node:, divergence:)
        chat = Chat.create!(book: book, user: user, mode: "alternative", alteration_type: "evenement",
                            suggestions_enabled: true, title: "Et si… #{node.title}".truncate(80),
                            setup: { KEY => { "event_key" => node.stable_key, "event_title" => node.title,
                                              "divergence" => divergence, "status" => "pending" } })
        user.books << book unless user.books.exists?(book.id)
        new(chat)
      end

      def initialize(chat)
        @chat = chat
      end

      delegate :id, :book, :updated_at, to: :chat
      def to_param = id.to_s

      def data = chat.setup.fetch(KEY, {})
      def event_key = data["event_key"]
      def event_title = data["event_title"]
      def divergence = data["divergence"]
      def status = data["status"]
      def pending? = status == "pending"
      def ready? = status == "ready"
      def failed? = status == "failed"
      def analysis = data["analysis"] || {}
      def hypotheses = Array(analysis["hypotheses"])
      def hypothesis = (hypotheses[data["hypothesis"]] if data["hypothesis"])
      def started? = chat.messages.exists?
      def effects = Array(analysis["consequences"]).to_h { |c| [c["key"], c] }

      def update!(**values)
        chat.update!(setup: chat.setup.merge(KEY => data.merge(values.stringify_keys)))
      end
    end
  end
end
