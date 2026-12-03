# Contexte d'une réponse tel que l'API le restitue (analyse, canaux, passages, résumés, faits, chronologie,
# itinéraire) : construit une fois après le calcul, conservé dans answer_records.payload, puis renvoyé tel
# quel lors d'une réutilisation. Les textes y sont recopiés : chunks et résumés sont immuables.
module Roman
  module Rag
    module AnswerPayload
      module_function

      def build(context, retrieval)
        analysis = retrieval.analysis
        {
          analysis: { intent: analysis.intent, scope: analysis.scope, keywords: analysis.keywords, profile: context.profile },
          channels: retrieval.active_channels,
          entities: retrieval.entity_matches.map { |m| { alias: m.normalized_alias, entity_id: m.entity_id } },
          passages: context.passages.each_with_index.map { |(chunk, unit), i| passage(chunk, unit, i) },
          summaries: [context.synopsis && summary(context.synopsis, "R"),
                      *context.summaries.map { |s| summary(s, "C#{s.position}") },
                      *context.macro_summaries.map { |s| summary(s, "M#{s.chunk.position}") }].compact,
          facts: context.facts.each_with_index.map { |r, i| fact(r, i) },
          timeline: context.timeline.map { |s| { label: s.label, chapter: s.chapter, text: s.text } },
          itinerary: context.itinerary.map { |s| { place: s.label, chapter: s.chapter } }
        }.deep_stringify_keys
      end

      def pages(chunk) = [chunk.page_start, chunk.page_end].compact.uniq.join("–")

      def summary(summary, label)
        chunk = summary.chunk
        { label: label, id: summary.id, level: summary.level, content: summary.content, structured: summary.structured,
          chapter: summary.chapter&.title || chunk&.chapter&.title, pages: chunk && pages(chunk), chunk_id: chunk&.id }
      end

      def passage(chunk, unit, index)
        { label: "S#{index + 1}", chunk_id: chunk.id, level: chunk.level, chapter: chunk.chapter&.title,
          pages: pages(chunk), text: chunk.content, rrf: unit.rrf_score, rerank: unit.rerank_score,
          final: unit.final_score, ranks: unit.channels }
      end

      def fact(relation, index)
        evidence = relation.relation_evidences.first
        { label: "F#{index + 1}", relation_id: relation.id, subject_id: relation.subject_entity_id,
          object_id: relation.object_entity_id, subject: relation.subject_entity.name,
          predicate: relation.predicate.label, object: relation.object_entity.name,
          confidence: relation.confidence_score.to_f.round(1), assertion: relation.assertion_type,
          quote: evidence&.quote, chunk_id: evidence&.chunk_id }
      end
    end
  end
end
