# Roman 2.0 : graphe et fiches d'entités.
module GraphsHelper
  ENTITY_TYPES = {
    "character" => "Personnages",
    "location" => "Lieux",
    "organization" => "Organisations",
    "object" => "Objets",
    "other" => "Autres"
  }.freeze

  # Nature d'une entité, au singulier (fiche, quand le synopsis ne lui donne pas de rôle).
  ENTITY_TYPE_NAMES = {
    "character" => "Personnage",
    "location" => "Lieu",
    "organization" => "Organisation",
    "object" => "Objet",
    "other" => "Élément du récit"
  }.freeze

  # Nature d'un fait du graphe (relations.assertion_type), dans les mots du lecteur.
  ASSERTIONS = {
    "explicit" => "écrit dans le texte",
    "inferred" => "déduit du texte",
    "interpreted" => "interprété"
  }.freeze

  # Questions proposées pour une entité, selon son type
  # (on ne demande pas « Qui est Suez ? »).
  # Guillemets et tournures neutres : pas d'accord ni d'article à deviner.
  def entity_questions(entity, partner_name)
    name = entity[:name]

    questions = case entity[:type]
                when "character"
                  [
                    "Qui est #{name} et quel est son rôle dans le roman ?",
                    "Quelle est l'évolution de #{name} au cours du récit ?"
                  ]
                when "location"
                  [
                    "Que se passe-t-il au lieu « #{name} » dans le roman ?",
                    "Quel rôle le lieu « #{name} » joue-t-il dans le récit ?"
                  ]
                when "organization"
                  ["Qu'est-ce que « #{name} » et quel rôle joue cette organisation dans le récit ?"]
                when "object"
                  ["Qu'est-ce que « #{name} » et quelle est son importance dans le récit ?"]
                else
                  ["Que représente « #{name} » dans le roman ?"]
                end

    questions << "Quel est le lien entre #{name} et #{partner_name} ?" if partner_name
    questions
  end

  # Voisins et liens de la fiche, sans les citations :
  # ajoutés à la carte par « Afficher ses liens ».
  def entity_neighbours(details)
    {
      nodes: [
        details[:entity].slice(:id, :name, :type, :mentions),
        *details[:nodes]
      ].uniq { |node| node[:id] },
      edges: details[:edges].map do |edge|
        edge.slice(:id, :source, :target, :label, :confidence)
      end
    }
  end

  # « Aussi appelé » : les noms courts et récurrents,
  # sans doublon ni alias cité une seule fois.
  def entity_aliases(entity, limit: 5)
    seen = Set[Roman::TextNormalizer.normalize(entity[:name])]

    entity[:aliases]
      .select { |a| a[:mentions].nil? || a[:mentions] >= 2 }
      .pluck(:alias)
      .select { |name| name.split.size <= 4 && seen.add?(Roman::TextNormalizer.normalize(name)) }
      .first(limit)
  end

  # Présence au fil du roman, préambule et parties exclus.
  def entity_presence(chapters)
    story = chapters.reject { |chapter| chapter[:preamble] || chapter[:part] }
    present = story.select { |chapter| chapter[:mentions].positive? }
    return if present.empty?

    "1re apparition : ch. #{present.first[:title]} · dernière : ch. #{present.last[:title]} · " \
      "dans #{present.size} chapitres sur #{story.size}"
  end
end
