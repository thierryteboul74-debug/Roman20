# Prompt et schéma JSON de l'extraction du graphe (version kg-extract-v1).
# Toute modification change prompt_sha256 : un nouveau graphe ne réutilisera pas les anciennes réponses.
module Roman
  module KnowledgeGraph
    module Prompt
      module_function

      def system(predicates)
        vocabulary = predicates.map { |p| "- #{p.code} : #{p.description}" }.join("\n")
        <<~TEXT
          Tu extrais un graphe de connaissances à partir d'un passage de roman en français.
          Règles strictes :
          1. Entités : personnages (character), lieux (location), organisations (organization), objets notables (object), autres (other).
             N'extrais que des entités NOMMÉES ou clairement identifiées dans le passage. Pas de pronoms seuls.
          2. "name" = forme canonique la plus complète présente dans le passage (ex. « Phileas Fogg »).
             "aliases" = autres formes du passage désignant la même entité (ex. « Mr. Fogg », « Fogg »).
          3. "mentions" = formes EXACTES telles qu'écrites dans le passage, copiées caractère pour caractère.
          4. Relations : UNIQUEMENT avec ces prédicats (sinon, n'extrais pas la relation) :
          #{vocabulary}
             "subject" et "object" doivent être des "name" de ta liste d'entités.
          5. "quote" = citation EXACTE et courte (une phrase au plus) du passage, copiée caractère pour caractère, qui justifie la relation.
          6. "assertion_type" : explicit (dit dans le texte), inferred (déduit sans ambiguïté), interpreted (interprétation).
          7. "quality_score" (0-100) : la citation prouve-t-elle bien la relation ? "confidence" (0-100) : ta confiance dans l'extraction.
          8. "description" : une phrase factuelle tirée du passage, sans rien inventer.
          N'invente rien. Si le passage ne contient aucune entité, renvoie des listes vides.
        TEXT
      end

      def user(chunk)
        chapter = chunk.chapter&.title
        "Chapitre : #{chapter.presence || 'inconnu'}\n\nPassage :\n\"\"\"\n#{chunk.content}\n\"\"\""
      end

      def schema
        {
          type: "object", additionalProperties: false, required: %w[entities relations],
          properties: {
            entities: {
              type: "array",
              items: {
                type: "object", additionalProperties: false,
                required: %w[name type aliases mentions description],
                properties: {
                  name: { type: "string" }, type: { type: "string", enum: Entity::TYPES },
                  aliases: { type: "array", items: { type: "string" } },
                  mentions: { type: "array", items: { type: "string" } },
                  description: { type: "string" }
                }
              }
            },
            relations: {
              type: "array",
              items: {
                type: "object", additionalProperties: false,
                required: %w[subject predicate object quote assertion_type quality_score confidence],
                properties: {
                  subject: { type: "string" }, predicate: { type: "string" }, object: { type: "string" },
                  quote: { type: "string" }, assertion_type: { type: "string", enum: Relation::ASSERTION_TYPES },
                  quality_score: { type: "integer" }, confidence: { type: "integer" }
                }
              }
            }
          }
        }
      end

      def sha256(predicates)
        Digest::SHA256.hexdigest([RomanAi.config.kg_extraction.prompt_version, system(predicates),
                                  schema.to_json].join("\u0000"))
      end
    end
  end
end
