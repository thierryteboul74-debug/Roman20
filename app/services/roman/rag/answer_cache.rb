# Cache PARTAGÉ des réponses du chatbot (étape 5.3) : une question déjà résolue sur le même graphe,
# avec le même prompt de réponse, est resservie sans nouveau calcul.
#
#   N1  même question normalisée (minuscules, sans accents ni ponctuation)           0 $, aucun appel
#   N2  questions voisines (pgvector, cosinus) de même intention et de même portée,
#       citant les mêmes entités du graphe                                           embedding déjà payé
#   N3  contrôle d'équivalence par le modèle (« Fix soupçonne Fogg » ≠ « Fogg soupçonne Fix ») ≈ 0,0001 $
#
# Seules les questions AUTONOMES sont partagées : conversation en mode `discussion`, sans altération,
# première question de la conversation (les questions de suivi dépendent de l'échange : hors cache).
module Roman
  module Rag
    class AnswerCache
      Hit = Struct.new(:record, :level, :similarity, :verified, keyword_init: true)

      SCHEMA = {
        type: "object", additionalProperties: false, required: %w[equivalent reason],
        properties: { equivalent: { type: "boolean" }, reason: { type: "string" } }
      }.freeze

      SYSTEM = <<~TEXT.freeze
        Tu compares deux questions posées sur le même roman. Elles sont ÉQUIVALENTES seulement si une même
        réponse complète et exacte convient aux deux : même information demandée, mêmes personnages, lieux et
        objets, dans les MÊMES rôles (qui fait quoi à qui), même période du récit. Une reformulation, un synonyme
        ou un ordre de mots différent ne change rien. Un sujet et un objet inversés, un autre personnage, une
        précision en plus ou en moins (une cause au lieu d'un fait, un moment au lieu d'un lieu) rendent les
        questions DIFFÉRENTES. Dans le doute, réponds false. Réponds en JSON : {"equivalent": bool, "reason": "…"}.
      TEXT

      def self.settings = RomanAi.config.answer_cache
      def self.enabled? = settings.present? && settings.enabled == true
      def self.normalize(question) = TextNormalizer.normalize(question)
      def self.question_sha256(question) = Digest::SHA256.hexdigest(normalize(question))

      # before_message_id : la question est déjà enregistrée (chat des lecteurs) ; seuls les messages
      # antérieurs comptent pour savoir si elle ouvre la conversation.
      def initialize(graph, chat:, gateway:, prompt_sha256:, reading_limit: nil, before_message_id: nil)
        @graph = graph
        @before_message_id = before_message_id
        @chat = chat
        @gateway = gateway
        @prompt_sha256 = prompt_sha256
        @reading_limit = reading_limit
      end

      # Question autonome : peut être servie depuis le cache et partagée avec d'autres lecteurs.
      def shareable?
        earlier = @chat.messages.where.not(content: [nil, ""])
        earlier = earlier.where(id: ...@before_message_id) if @before_message_id
        @chat.mode == "discussion" && @chat.alteration_type.blank? && !earlier.exists?
      end

      # N1 : même question normalisée.
      def exact(question)
        record = servable.where(question_sha256: self.class.question_sha256(question)).order(created_at: :desc).first
        record && Hit.new(record: record, level: "exact", similarity: 1.0, verified: false)
      end

      # N2 (+ N3) : question voisine citant les mêmes entités (et, selon la configuration, de même intention et
      # portée : toujours exigé sans contrôle IA).
      def similar(question, analysis, vector, entity_order)
        settings = self.class.settings
        verify = settings.verify_with_llm == true
        threshold = (verify ? settings.candidate_similarity : settings.strict_similarity).to_f
        candidates = servable.where.not(question_embedding: nil)
        if !verify || settings.same_intent_and_scope != false
          candidates = candidates.where(intent: analysis.intent.to_s, scope: analysis.scope.to_s)
        end
        candidates = candidates
                             .nearest_neighbors(:question_embedding, vector, distance: "cosine")
                             .first(settings.candidates.to_i.clamp(1, 10))
        candidates.each do |record|
          similarity = 1.0 - record.neighbor_distance.to_f
          next if similarity < threshold
          next unless self.class.same_entities?(entity_order, record.payload["entity_order"], ordered: !verify)
          next if verify && !equivalent?(question, record.question)

          return Hit.new(record: record, level: "similar", similarity: similarity.round(4), verified: verify)
        end
        nil
      end

      # Entités du graphe citées par la question, dans l'ordre où elles apparaissent.
      def self.entity_order(question, matches)
        text = " #{normalize(question)} "
        matches.sort_by { |m| text.index(" #{m.normalized_alias} ") || text.length }.map(&:entity_id).uniq
      end

      # Sans contrôle IA, l'ordre des entités doit aussi être le même (garde-fou contre les inversions).
      def self.same_entities?(left, right, ordered:)
        left = Array(left)
        right = Array(right)
        ordered ? left == right : left.sort == right.sort
      end

      # N3 : contrôle d'équivalence par le modèle (public pour la mesure de précision, roman:cache_probe).
      def equivalent?(question, other)
        settings = self.class.settings
        prompt = "Question A : #{question.to_s.squish}\nQuestion B : #{other.to_s.squish}"
        result = @gateway.complete_json_for_conversation(chat: @chat, purpose: "cache_check", model: settings.model,
                                                         system: SYSTEM, prompt: prompt, schema: SCHEMA,
                                                         max_tokens: settings.max_output_tokens.to_i)
        result["equivalent"] == true
      rescue AiBudget::Exceeded
        raise
      rescue StandardError => e
        Rails.logger.warn("[answer_cache] contrôle d'équivalence impossible : #{e.class} #{e.message}")
        false # dans le doute, on recalcule
      end

      private

      def servable = AnswerRecord.servable(@graph, @prompt_sha256, @reading_limit)
    end
  end
end
