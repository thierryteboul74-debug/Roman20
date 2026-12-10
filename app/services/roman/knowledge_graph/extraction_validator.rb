# Vérifie la réponse du LLM contre le TEXTE du chunk : seules les formes et citations retrouvées
# littéralement sont conservées (positions calculées). Tout le reste est rejeté avec un motif.
module Roman
  module KnowledgeGraph
    class ExtractionValidator
      def initialize(chunk, predicate_codes)
        @locator = QuoteLocator.new(chunk.content)
        @codes = predicate_codes
      end

      # Retourne { "entities" => [...], "relations" => [...], "rejections" => [...] } (prêt pour chunk_extractions.result)
      def call(parsed)
        rejections = []
        entities = Array(parsed["entities"]).filter_map { |e| validate_entity(e, rejections) }
        names = entities.map { |e| e["name"] }
        relations = Array(parsed["relations"]).filter_map { |r| validate_relation(r, names, rejections) }
        { "entities" => entities, "relations" => relations, "rejections" => rejections }
      end

      private

      def validate_entity(entity, rejections)
        name = entity["name"].to_s.strip
        return reject(rejections, "entity_without_name", entity) if name.empty? || TextNormalizer.normalize(name).empty?

        surfaces = ([name] + Array(entity["aliases"]) + Array(entity["mentions"])).map { |s| s.to_s.strip }.uniq
        mentions = surfaces.flat_map { |surface| occurrences(surface) }.uniq { |m| [m["start"], m["end"]] }
        return reject(rejections, "entity_not_found_in_text", entity) if mentions.empty?

        { "name" => name, "type" => Entity::TYPES.include?(entity["type"]) ? entity["type"] : "other",
          "aliases" => surfaces, "description" => entity["description"].to_s.truncate(500), "mentions" => mentions }
      end

      def validate_relation(relation, names, rejections)
        return reject(rejections, "unknown_predicate", relation) unless @codes.include?(relation["predicate"])
        unless names.include?(relation["subject"]) && names.include?(relation["object"])
          return reject(rejections, "unresolved_entity", relation)
        end
        return reject(rejections, "self_relation", relation) if relation["subject"] == relation["object"]

        quote = locate(relation["quote"].to_s.strip)
        return reject(rejections, "quote_not_found_in_text", relation) unless quote

        relation.slice("subject", "predicate", "object", "assertion_type").merge(
          "quote" => quote, "quality_score" => relation["quality_score"].to_i.clamp(0, 100),
          "confidence" => relation["confidence"].to_i.clamp(0, 100)
        )
      end

      # Occurrences dans le chunk (Roman::QuoteLocator : forme exacte d'abord, puis tolérance sur les blancs, les
      # apostrophes et la casse). On enregistre TOUJOURS le texte réel du chunk.
      def occurrences(surface)
        return [] if surface.length < 2

        @locator.matches(surface).map { |m| { "surface" => m.text, "start" => m.start, "end" => m.end } }
      end

      def locate(quote)
        found = @locator.locate(quote)
        found && { "text" => found.text, "start" => found.start, "end" => found.end }
      end

      def reject(rejections, reason, payload)
        rejections << { "reason" => reason, "payload" => payload }
        nil
      end
    end
  end
end
