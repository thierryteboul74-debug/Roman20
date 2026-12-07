# Roman 2.0 : graphe et fiches d'entités.
module GraphsHelper
  ENTITY_TYPES = { "character" => "Personnages", "location" => "Lieux", "organization" => "Organisations",
                   "object" => "Objets", "other" => "Autres" }.freeze
  # Nature d'une entité, au singulier (fiche, quand le synopsis ne lui donne pas de rôle)
  ENTITY_TYPE_NAMES = { "character" => "Personnage", "location" => "Lieu", "organization" => "Organisation",
                        "object" => "Objet", "other" => "Élément du récit" }.freeze
  # Nature d'un fait du graphe (relations.assertion_type), dans les mots du lecteur.
  ASSERTIONS = { "explicit" => "écrit dans le texte", "inferred" => "déduit du texte",
                 "interpreted" => "interprété" }.freeze

  # Questions proposées pour une entité, selon son type (on ne demande pas « Qui est Suez ? »).
  # Guillemets et tournures neutres : pas d'accord ni d'article à deviner (« à Suez », « en Inde »…).
  # « Mon exploration » : progression unique, en % de la somme des quatre dimensions (personnages, entités,
  # relations, chapitres) : ce que le lecteur a exploré, sur tout ce qu'il y a à explorer. « < 1 » plutôt que 0
  # dès qu'il a commencé.
  def exploration_progress(stats)
    done = stats.values_at(:characters_visited, :entities_visited, :relations_traversed, :chapters_touched).sum
    total = stats.values_at(:characters_total, :entities_total, :relations_total, :chapters_total).sum
    return "0" if done.zero? || total.zero?

    percent = (100.0 * done / total).round
    percent.zero? ? "< 1" : [percent, 100].min.to_s
  end

  def entity_questions(entity, partner_name)
    name = entity[:name]
    questions = case entity[:type]
                when "character" then ["Qui est #{name} et quel est son rôle dans le roman ?",
                                       "Quelle est l'évolution de #{name} au cours du récit ?"]
                when "location" then ["Que se passe-t-il au lieu « #{name} » dans le roman ?",
                                      "Quel rôle le lieu « #{name} » joue-t-il dans le récit ?"]
                when "organization" then ["Qu'est-ce que « #{name} » et quel rôle joue cette organisation dans le récit ?"]
                when "object" then ["Qu'est-ce que « #{name} » et quelle est son importance dans le récit ?"]
                else ["Que représente « #{name} » dans le roman ?"]
                end
    questions << "Quel est le lien entre #{name} et #{partner_name} ?" if partner_name
    questions
  end

  # Voisins et liens de la fiche, sans les citations : ajoutés à la carte par « Afficher ses liens ».
  def entity_neighbours(details)
    { nodes: [details[:entity].slice(:id, :name, :type, :mentions), *details[:nodes]].uniq { |node| node[:id] },
      edges: details[:edges].map { |edge| edge.slice(:id, :source, :target, :label, :confidence) } }
  end

  # « Aussi appelé » : les noms courts et récurrents (un bout de phrase pris pour un alias à l'extraction, cité une
  # seule fois, est écarté), sans doublon
  def entity_aliases(entity, limit: 5)
    seen = Set[Roman::TextNormalizer.normalize(entity[:name])]
    entity[:aliases].select { |a| a[:mentions].nil? || a[:mentions] >= 2 }.pluck(:alias)
                    .select { |name| name.split.size <= 4 && seen.add?(Roman::TextNormalizer.normalize(name)) }
                    .first(limit)
  end

  # « 1re apparition : ch. I · dernière : ch. X · présent dans 8 chapitres sur 37 » (préambule exclu).
  def entity_presence(chapters)
    story = chapters.reject { |chapter| chapter[:preamble] || chapter[:part] }
    present = story.select { |chapter| chapter[:mentions].positive? }
    return if present.empty?

    "1re apparition : ch. #{present.first[:title]} · dernière : ch. #{present.last[:title]} · " \
      "dans #{present.size} chapitres sur #{story.size}"
  end
end
