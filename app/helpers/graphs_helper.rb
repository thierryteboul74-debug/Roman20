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

  # Libellé court d'une partie au-dessus de la frise, dans les mots du livre : « PREMIÈRE PARTIE — LES MAIRES »
  # donne « Partie 1 », « LIVRE III » donne « Livre III », « Part 2 – Proper Gauge » donne « Part 2 ». Un titre
  # numéroté sans mot de division (« I. La Révolution cognitive ») devient « Partie I ». Sinon : le titre lui-même.
  PART_WORDS = %w[partie part livre book tome volume section chant acte episode époque].freeze
  PART_ORDINALS = {
    "premier" => 1, "premiere" => 1, "first" => 1, "deuxieme" => 2, "second" => 2, "seconde" => 2, "troisieme" => 3,
    "third" => 3, "quatrieme" => 4, "fourth" => 4, "cinquieme" => 5, "fifth" => 5, "sixieme" => 6, "sixth" => 6,
    "septieme" => 7, "seventh" => 7, "huitieme" => 8, "eighth" => 8, "neuvieme" => 9, "ninth" => 9,
    "dixieme" => 10, "tenth" => 10
  }.freeze

  def strip_part_label(title)
    words = title.to_s.squish.split(/[\s.:—–-]+/).reject(&:empty?).first(4)
    kind = words.index { |word| PART_WORDS.include?(I18n.transliterate(word).downcase) }
    number = kind ? part_number(words, kind + 1) || part_number(words, kind - 1) : part_number(words, 0)
    return title.to_s.squish unless number

    "#{kind ? words[kind].capitalize : 'Partie'} #{number}"
  end

  # Numéro d'une partie : ordinal en toutes lettres (« Première » : 1), chiffres, ou chiffres romains tels quels
  def part_number(words, index)
    word = words[index] if index.between?(0, words.size - 1)
    return unless word

    PART_ORDINALS[I18n.transliterate(word).downcase] || (word.upcase if word.match?(/\A(\d+|[IVXLC]+)\z/i))
  end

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
end
