# WI-1b : relie un nom écrit par le modèle (« Mrs. Aouda », « le guide Parsi », « Forêt d'Inde ») à une entité du
# graphe du backbone, par correspondance EXACTE sur les alias normalisés : le nom entier d'abord, puis ses noms
# propres (suites de mots à majuscule). Un mot commun (« la femme ») n'est jamais rapproché d'un alias : mieux vaut
# un nom non résolu (noté dans les sources de l'événement) qu'un mauvais personnage.
# Le graphe ne sert qu'à résoudre les identités, jamais de source de faits (§ 10).
module Roman
  module Narrative
    class ParticipantResolver
      LOCATION_TYPES = %w[location].freeze
      ACTOR_TYPES = (Entity::TYPES - LOCATION_TYPES).freeze
      # Un lieu est d'abord cherché parmi les lieux du graphe, puis parmi les organisations : le récit se passe
      # aussi dans une institution (« au Reform-Club », « chez le consul »), que le graphe range en organisation.
      PLACE_TYPES = [LOCATION_TYPES, %w[organization]].freeze
      PROPER_NAMES = /\p{Lu}[\p{L}\p{M}'’.-]*(?:\s+\p{Lu}[\p{L}\p{M}'’.-]*)*/
      MIN_LENGTH = 3

      def initialize(graph)
        @types = graph.entities.pluck(:id, :entity_type).to_h
        @aliases = EntityAlias.where(graph_version_id: graph.id)
                              .pluck(:normalized_alias, :entity_id, :mention_count).group_by(&:first)
        @cache = {}
      end

      # entity_id ou nil ; location: true pour un lieu, sinon un acteur (personnage, organisation, objet…).
      def resolve(name, location: false)
        @cache[[name, location]] ||= (location ? PLACE_TYPES : [ACTOR_TYPES]).lazy.filter_map do |allowed|
          forms(name).lazy.filter_map { |form| best(@aliases[form], allowed) }.first
        end.first
      end

      private

      def forms(name)
        runs = name.to_s.scan(PROPER_NAMES)
        ([name] + runs + runs.flat_map(&:split)).map { |text| TextNormalizer.normalize(text) }
                                                .select { |text| text.length >= MIN_LENGTH }.uniq
      end

      def best(rows, allowed)
        totals = Array(rows).select { |_, id, _| allowed.include?(@types[id]) }
                            .group_by { |_, id, _| id }.transform_values { |list| list.sum { |*, n| n.to_i } }
        totals.max_by { |id, mentions| [mentions, -id] }&.first
      end
    end
  end
end
