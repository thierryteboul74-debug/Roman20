# Roman 2.0, What If dans le chat : ce que le conteur (ChatResponseJob) reçoit du Narrative Backbone pour écrire
# l'histoire alternative. Aucun appel IA, lecture seule.
#
# Le point de départ est fixé au premier message et gardé dans chats.setup["branch"] (l'état de la branche : les
# messages suivants le reçoivent aussi) :
#   - une suggestion du backbone envoyée telle quelle : son moment du roman (event_key) ou son personnage (entity_id) ;
#   - sinon une idée libre du lecteur ("free") : le conteur reçoit la suite des grands moments du roman.
# Le conteur ne présente pas d'hypothèses à choisir : il envisage les suites possibles et développe librement celle
# qui lui paraît la plus riche et la plus cohérente (décision du porteur du projet, 9 décembre 2026).
# CANON : pour un moment du roman, la citation du texte est placée par le code avant le premier passage (jamais
# réécrite par le modèle) ; le reste est une invention, présentée comme telle.
module Roman
  module WhatIf
    class Brief
      KEY = "branch".freeze
      BEFORE = 12
      AFTER = 12
      OUTLINE = 25

      CHOOSE = <<~TEXT.freeze
        Avant d'écrire, envisage en silence plusieurs suites plausibles à ce changement, en tenant compte des conditions
        des grands moments du roman (qui doit être où, avec qui, en sachant quoi). Choisis librement celle qui te paraît
        la plus riche et la plus cohérente, puis raconte-la : n'énumère pas les autres et ne demande pas au lecteur de
        choisir. Une succession dans le temps n'est pas une causalité : ce que le changement n'atteint pas se passe
        comme dans le roman.
      TEXT
      CONTINUE = "Poursuis la branche déjà engagée dans la conversation, en restant cohérent avec ce qui a été raconté.".freeze

      # Fixe le point de départ au premier message du lecteur (sans effet ensuite). Retourne le Brief.
      def self.anchor!(chat, question)
        if chat.setup[KEY].blank? && chat.messages.where(role: "user").count <= 1
          text = question.content.to_s.squish
          starter = Array(chat.setup["starter_branches"]).find { |s| s["question"].to_s.squish.casecmp?(text) }
          branch = starter ? starter.slice("question", "event_key", "entity_id") : { "question" => text.truncate(400), "free" => true }
          chat.update!(setup: chat.setup.merge(KEY => branch))
        end
        new(chat)
      end

      def initialize(chat)
        @chat = chat
        @book = chat.book
        @branch = chat.setup.to_h[KEY].to_h
      end

      def present? = @branch.present? && arc.available?

      # Consignes ajoutées au prompt du conteur ; "" sans backbone ou pour une ancienne conversation.
      def instructions(first:)
        return "" unless present?

        body = if node then event_context
               elsif profile then character_context
               else outline_context
               end
        "\n#{body}\n#{first ? CHOOSE : CONTINUE}"
      end

      # CANON, avant le premier passage : le moment tel que le roman le raconte (citation exacte du texte).
      def canon_prefix
        return "" unless present? && node

        quote = arc.quotes(node).first
        quote ? "> **Dans le roman** (#{arc.chapter_label(node)}) : « #{quote} »\n\n" : ""
      end

      private

      def arc
        @arc ||= Arc.new(@book, user: (@chat.user if Roman::Rag::Perspective.guard_active?(@chat)))
      end

      def node
        return @node if defined?(@node)

        @node = @branch["event_key"].present? ? arc.find(@branch["event_key"]) : nil
      end

      def profile
        return @profile if defined?(@profile)

        @profile = (arc.backbone.character_profiles.includes(:entity).find_by(entity_id: @branch["entity_id"]) if @branch["entity_id"].present?)
      end

      def event_context
        quote = arc.quotes(node).first
        <<~TEXT
          Point de départ choisi par le lecteur : « #{@branch['question']} »
          Ce moment dans le roman (#{arc.chapter_label(node)}) : #{node.title}. #{node.description.squish}
          #{"Ce que dit le texte : « #{quote} » (déjà affiché au lecteur avant ton texte : ne le recopie pas)." if quote}

          Déjà arrivé dans le roman avant ce moment (rien d'autre n'a encore eu lieu : un personnage rencontré plus tard
          dans le livre n'est pas encore connu, un événement postérieur n'est pas un souvenir) :
          #{lines(arc.before(node, BEFORE)).presence || '- le tout début du roman'}

          Grands moments qui suivent dans le roman (ce que le changement peut modifier, supprimer ou laisser intact) :
          #{lines(arc.after(node).first(AFTER), detail: true).presence || '- la fin du roman'}
        TEXT
      end

      def character_context
        <<~TEXT
          Point de départ choisi par le lecteur : « #{@branch['question']} »
          Fiche de #{profile.entity.name}, établie à partir du texte : #{profile.summary.squish}
          Seul ce trait change ; choisis toi-même la scène du roman où ce changement compte le plus.

          Grands moments du roman, dans l'ordre de l'histoire :
          #{lines(arc.nodes.first(OUTLINE))}
        TEXT
      end

      def outline_context
        <<~TEXT
          Idée du lecteur : « #{@branch['question']} »
          Grands moments du roman, dans l'ordre de l'histoire (pour situer le changement et ses conséquences) :
          #{lines(arc.nodes.first(OUTLINE))}
        TEXT
      end

      def lines(nodes, detail: false)
        nodes.map do |n|
          detail ? "- #{n.title} : #{n.description.squish.truncate(180)}" : "- #{n.title}"
        end.join("\n")
      end
    end
  end
end
