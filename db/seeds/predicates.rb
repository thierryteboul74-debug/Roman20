# Roman 2.0 : vocabulaire FERMÉ des relations du Knowledge Graph (db/seeds/predicates.yml).
# Idempotent : relançable autant de fois que l'on veut. Un prédicat retiré du fichier YAML est
# DÉSACTIVÉ (jamais supprimé : des relations déjà extraites peuvent le référencer).
# Chargé par db/seeds.rb, dans tous les environnements (le pipeline en a besoin).
predicates = YAML.load_file(Rails.root.join("db/seeds/predicates.yml"))
predicates.each do |attrs|
  predicate = Predicate.find_or_initialize_by(code: attrs["code"])
  predicate.update!(attrs.slice("label", "category", "is_symmetric", "description").merge("active" => true))
end
Predicate.where.not(code: predicates.map { |p| p["code"] }).update_all(active: false)

puts "Roman 2.0 : #{Predicate.active.count} prédicats actifs" unless Rails.env.test?
