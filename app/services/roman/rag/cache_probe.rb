# Étape 5.3, phase B : mesure de la PRÉCISION du cache des réponses (AnswerCache) sur le vrai livre,
# avec les règles de production : même intention et portée, mêmes entités, similarité cosinus, contrôle IA.
# Aucune réponse n'est générée : 1 appel d'embeddings (toutes les questions) + 1 contrôle IA par paire
# qui cite les mêmes entités (même sous le seuil ou d'analyse différente, pour choisir la règle). Coût ≈ 0,01 $.
#   Roman::Rag::CacheProbe.new(book, chat:).call(pairs_yaml) # => Hash (résultats et synthèse)
module Roman
  module Rag
    class CacheProbe
      def initialize(book, chat:, gateway: Roman::Ai::Gateway.new)
        @book = book
        @graph = book.active_graph_version or raise Answerer::NoActiveGraph, "aucun graphe actif"
        @chat = chat
        @gateway = gateway
        @settings = AnswerCache.settings
      end

      def call(pairs_path, questions_path)
        originals = YAML.load_file(questions_path)["questions"].to_h { |q| [q["id"], q["question"]] }
        cases = YAML.load_file(pairs_path)["pairs"].flat_map do |id, spec|
          spec["paraphrases"].map { |text| { id: id, kind: "paraphrase", original: originals.fetch(id), variant: text } } +
            [{ id: id, kind: "trap", original: originals.fetch(id), variant: spec["trap"] }]
        end
        texts = (originals.values + cases.map { |c| c[:variant] }).uniq
        vectors = texts.zip(@gateway.embed_for_conversation(texts, chat: @chat)).to_h
        cache = AnswerCache.new(@graph, chat: @chat, gateway: @gateway, prompt_sha256: Answerer.prompt_sha256)
        results = cases.map { |c| evaluate(c, vectors, cache) }
        { graph_id: @graph.id, settings: @settings.to_h, measured_at: Time.current, results: results,
          summary: summary(results) }
      end

      private

      def evaluate(item, vectors, cache)
        a = QueryAnalyzer.call(item[:original])
        b = QueryAnalyzer.call(item[:variant])
        order_a = AnswerCache.entity_order(item[:original], Roman::AliasResolver.new(@graph).resolve(item[:original]))
        order_b = AnswerCache.entity_order(item[:variant], Roman::AliasResolver.new(@graph).resolve(item[:variant]))
        similarity = cosine(vectors[item[:original]], vectors[item[:variant]])
        same_analysis = a.intent == b.intent && a.scope == b.scope
        same_entities = AnswerCache.same_entities?(order_a, order_b, ordered: false)
        exact = AnswerCache.normalize(item[:original]) == AnswerCache.normalize(item[:variant])
        llm = same_entities ? cache.equivalent?(item[:original], item[:variant]) : nil
        item.merge(similarity: similarity.round(4), intents: [a.intent, b.intent], scopes: [a.scope, b.scope],
                   entities: [order_a, order_b], same_analysis: same_analysis, same_entities: same_entities,
                   llm_equivalent: llm, exact: exact,
                   reused_with_llm: exact || (same_analysis && same_entities && similarity >= @settings.candidate_similarity && llm == true),
                   reused_llm_any_analysis: exact || (same_entities && similarity >= @settings.candidate_similarity && llm == true),
                   reused_strict: exact || (same_analysis && AnswerCache.same_entities?(order_a, order_b, ordered: true) &&
                                            similarity >= @settings.strict_similarity))
      end

      def cosine(u, v)
        dot = u.zip(v).sum { |x, y| x * y }
        dot / (Math.sqrt(u.sum { |x| x * x }) * Math.sqrt(v.sum { |x| x * x }))
      end

      def summary(results)
        paraphrases = results.select { |r| r[:kind] == "paraphrase" }
        traps = results.select { |r| r[:kind] == "trap" }
        rate = ->(list, key) { list.empty? ? 0 : (100.0 * list.count { |r| r[key] } / list.size).round(1) }
        thresholds = [0.75, 0.80, 0.85, 0.90, 0.93, 0.95].to_h do |t|
          ok = ->(r) { r[:exact] || (r[:same_analysis] && r[:same_entities] && r[:similarity] >= t && r[:llm_equivalent] == true) }
          any = ->(r) { r[:exact] || (r[:same_entities] && r[:similarity] >= t && r[:llm_equivalent] == true) }
          [t, { paraphrases_reused: paraphrases.count(&ok), traps_reused: traps.count(&ok),
                any_analysis_paraphrases: paraphrases.count(&any), any_analysis_traps: traps.count(&any) }]
        end
        { paraphrases: paraphrases.size, traps: traps.size,
          with_llm: { paraphrase_reuse_pct: rate.call(paraphrases, :reused_with_llm), traps_reused: traps.count { |r| r[:reused_with_llm] } },
          with_llm_any_analysis: { paraphrase_reuse_pct: rate.call(paraphrases, :reused_llm_any_analysis),
                                   traps_reused: traps.count { |r| r[:reused_llm_any_analysis] } },
          strict: { paraphrase_reuse_pct: rate.call(paraphrases, :reused_strict), traps_reused: traps.count { |r| r[:reused_strict] } },
          blocked_by: {
            analysis: paraphrases.count { |r| !r[:same_analysis] },
            entities: paraphrases.count { |r| r[:same_analysis] && !r[:same_entities] },
            llm: paraphrases.count { |r| r[:same_analysis] && r[:llm_equivalent] == false },
            similarity: paraphrases.count { |r| r[:llm_equivalent] && r[:similarity] < @settings.candidate_similarity }
          },
          by_threshold: thresholds,
          llm_on_traps: traps.count { |r| r[:llm_equivalent] == true } }
      end
    end
  end
end
