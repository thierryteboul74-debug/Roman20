# Roman 2.0, What If (première version utilisable) : l'arc narratif d'un livre, RESSOURCE INTERNE.
# Les événements MAJEURS du registre (backbone actif, WI-1b, Roman::Narrative::MajorEvents), dans l'ordre de
# l'histoire. L'arc n'est jamais montré au lecteur (décision d'équipe, 9 décembre 2026) : il porte les embranchements
# proposés (couche « branches » du backbone) et donne au modèle la suite de l'histoire. Lecture seule, aucun appel IA.
#   - Marque-page : aucun événement au-delà du dernier chapitre lu (comme l'Explorer et le Chat).
#   - Seuls les événements confirmés par une citation du texte sont montrés (verified, human_validated).
#   - Point de divergence suggéré : une décision, un obstacle, un conflit ou une rencontre (là où l'histoire
#     aurait pu tourner autrement). Indicatif, en attendant le score de bifurcation du graphe causal.
module Roman
  module WhatIf
    class Arc
      SUGGESTIONS = 6
      DIVERGENCE_TYPES = %w[decision obstacle conflict encounter].freeze
      CANON_STATUSES = %w[verified human_validated].freeze # seulement les moments confirmés par une citation

      Node = Struct.new(:event, :place, :divergence, keyword_init: true) do
        delegate :stable_key, :title, :description, :event_type, :chapter, to: :event
        def to_param = stable_key
      end
      Suggestion = Struct.new(:node, :question, keyword_init: true) do
        delegate :stable_key, :title, :chapter, :place, to: :node
      end

      # Backbone sans couche « branches » (construit avant elle) : questions par type de moment, génériques à dessein
      # pour rester vraies quel que soit l'événement.
      QUESTIONS = {
        "decision" => ->(who) { who ? "Et si #{who} avait choisi autrement ?" : "Et si ce choix avait été différent ?" },
        "action" => ->(who) { who ? "Et si #{who} n'avait pas fait cela ?" : "Et si cela ne s'était pas produit ?" },
        "encounter" => ->(_) { "Et si cette rencontre n'avait pas eu lieu ?" },
        "obstacle" => ->(_) { "Et si cet obstacle avait tout arrêté ?" },
        "conflict" => ->(_) { "Et si ce conflit avait tourné autrement ?" }
      }.freeze

      attr_reader :book, :backbone, :reading_limit

      def initialize(book, user: nil)
        @book = book
        @backbone = book.active_narrative_backbone
        @reading_limit = Roman::Rag::Perspective.reading_limit_for(user, book) if user
      end

      def available? = nodes.size >= 2

      # L'arc s'arrête au marque-page : la suite existe mais reste masquée.
      def truncated? = reading_limit.present? && visible_events.size < all_events.size

      def nodes
        @nodes ||= begin
          majors = major_events
          place = majors.lazy.filter_map { |event| location_of(event) }.first # début sans lieu : le premier lieu connu
          majors.map do |event|
            place = location_of(event) || place
            Node.new(event: event, place: place, divergence: DIVERGENCE_TYPES.include?(event.event_type))
          end
        end
      end

      def find(key) = nodes.find { |node| node.stable_key == key.to_s }

      # Les embranchements à proposer, en mots simples : ceux du backbone (couche « branches »), sans ceux qui sont
      # au-delà du marque-page ; à défaut (moins de trois), des questions génériques réparties dans l'histoire.
      def suggestions(count = SUGGESTIONS)
        @suggestions ||= stored_suggestions.size >= 3 ? stored_suggestions : generic_suggestions(count)
      end

      # Les embranchements du backbone seulement (couche « branches »), sans ceux qui sont au-delà du marque-page.
      def stored_suggestions
        @stored_suggestions ||= branch_points.filter_map do |point|
          node = nodes.find { |n| n.event.id == point.narrative_event_id }
          Suggestion.new(node: node, question: point.question) if node
        end
      end

      def before(node, count = 4) = nodes.take_while { |n| n != node }.last(count)
      def after(node) = nodes.drop_while { |n| n != node }.drop(1)

      # Ce que le texte dit de l'événement : la citation confirmée, étendue à la phrase entière du roman (la preuve
      # retenue par la vérification peut commencer ou finir au milieu d'une phrase). Jamais une citation contredite.
      # Une citation qui finit en suspens (« …ainsi conçue : », coupée par la fin du passage) passe après les
      # autres ; si elle reste la seule, sa fin devient « … ».
      def quotes(node, limit = 1)
        texts = node.event.narrative_evidences.select { |e| e.verdict == "supported" }.map { |e| whole_sentences(e) }
        texts.sort_by.with_index { |text, i| [hanging?(text) ? 1 : 0, i] }.first(limit).map do |text|
          hanging?(text) ? "#{text.sub(/[\s:;,–-]+\z/, '')}…" : text
        end
      end

      def chapter_label(node) = Roman::Narrative::MajorEvents.reader_chapter_label(node.chapter)

      def characters(node)
        node.event.narrative_participants.select { |p| %w[agent patient witness].include?(p.role) }
            .map { |p| p.entity.name }.uniq
      end

      private

      def all_events
        @all_events ||= if backbone
                          backbone.narrative_events.where(validation_status: CANON_STATUSES)
                                  .includes(:chapter, narrative_evidences: :chunk, narrative_participants: :entity)
                                  .order(:story_order).to_a
                        else
                          []
                        end
      end

      def visible_events
        @visible_events ||= reading_limit ? all_events.select { |e| e.chapter.position <= reading_limit } : all_events
      end

      def major_events = Roman::Narrative::MajorEvents.call(visible_events)

      def branch_points
        backbone ? backbone.narrative_branch_points.order(:rank).to_a : []
      end

      SENTENCE_END = /[.!?…](?:\s*»)?(?=\s|\z)/
      MAX_QUOTE = 420

      def whole_sentences(evidence)
        text = evidence.chunk.content.to_s
        from = text.rindex(SENTENCE_END, [evidence.start_char - 1, 0].max)
        from = from ? from + text[from..][SENTENCE_END].length : 0
        to = text.index(SENTENCE_END, [evidence.end_char - 1, 0].max)
        to = to ? to + text[to..][SENTENCE_END].length : text.length
        sentence = text[from...to].to_s.squish.delete_prefix("– ").delete_prefix("« ").delete_suffix(" »")
        sentence.length.between?(evidence.quote.length, MAX_QUOTE) ? sentence : evidence.quote.squish
      end

      # L'arc découpé en tranches, dans chacune le meilleur point de divergence : un type de moment pas encore proposé
      # (pour varier les questions), une décision, le plus important. En attendant le score de bifurcation.
      def generic_suggestions(count)
        candidates = nodes.select { |n| QUESTIONS.key?(n.event_type) }
        return [] if candidates.empty?

        used = []
        candidates.each_slice((candidates.size / count.to_f).ceil).map do |slice|
          node = slice.max_by do |n|
            [used.include?(n.event_type) ? 0 : 1, n.event_type == "decision" ? 1 : 0, n.event.importance, -n.event.story_order]
          end
          used << node.event_type
          Suggestion.new(node: node, question: QUESTIONS.fetch(node.event_type).call(agent_name(node)))
        end
      end

      # Le personnage qui agit, sous la forme qu'emploie le titre (« Fogg » pour Phileas Fogg).
      def agent_name(node)
        name = node.event.narrative_participants.find { |p| p.role == "agent" }&.entity&.name
        return unless name

        name.split.reverse.find { |word| word.length > 2 && node.title.include?(word) } || name
      end

      def hanging?(text) = !text.match?(/[.!?…»"]\s*\z/)

      def location_of(event)
        event.narrative_participants.find { |p| p.role == "location" }&.entity&.name
      end
    end
  end
end
