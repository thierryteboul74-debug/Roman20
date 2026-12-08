# ==========================================
# 0. DATABASE PROTECTION
# ==========================================

# Roman 2.0 : vocabulaire du Knowledge Graph
# (idempotent, jamais supprimé).
load Rails.root.join("db/seeds/predicates.rb")

# Protection des corpus et graphes immuables.
if CorpusVersion.exists?
  abort "Seeds interrompus : au moins un livre a un corpus Roman 2.0 (données immuables). " \
        "Pour repartir de zéro : bin/rails db:reset (le PDF devra être retraité, appels IA payants)."
end


# ==========================================
# 1. USERS
# ==========================================

puts "Creating users..."

lucas = User.find_or_create_by!(
  email: "lucas@example.com"
) do |user|
  user.first_name = "Lucas"
  user.last_name = "Martin"
  user.password = "password123"
  user.language = "fr"
end

emma = User.find_or_create_by!(
  email: "emma@example.com"
) do |user|
  user.first_name = "Emma"
  user.last_name = "Dubois"
  user.password = "password456"
  user.language = "fr"
  user.admin = true
end


# ==========================================
# 2. AUTHORS
# ==========================================

puts "Creating authors..."

jules_verne = Author.find_or_create_by!(
  first_name: "Jules",
  last_name: "Verne"
) do |author|
  author.bio = <<~TEXT.strip
    Écrivain français né en 1828 et mort en 1905.
    Célèbre pour ses romans d'aventure et
    d'anticipation scientifique.
  TEXT
end

lewis_carroll = Author.find_or_create_by!(
  first_name: "Lewis",
  last_name: "Carroll"
) do |author|
  author.bio = <<~TEXT.strip
    Écrivain et mathématicien britannique né
    en 1832 et mort en 1898. De son vrai nom
    Charles Lutwidge Dodgson, il est connu
    pour ses récits imaginaires et absurdes.
  TEXT
end


# ==========================================
# 3. GENRES
# ==========================================

puts "Creating genres..."

aventure = Genre.find_or_create_by!(name: "Aventure")
fantastique = Genre.find_or_create_by!(name: "Fantastique")
classique = Genre.find_or_create_by!(name: "Classique")
jeunesse = Genre.find_or_create_by!(name: "Jeunesse")


# ==========================================
# 4. BOOKS
# ==========================================

puts "Creating books..."

# ------------------------------------------
# Le Tour du monde en quatre-vingts jours
# ------------------------------------------

tour_du_monde = Book.find_or_create_by!(
  title: "Le Tour du monde en quatre-vingts jours",
  author: jules_verne
) do |book|
  book.awards = nil
  book.publication_year = 1873
  book.page_number = 320

  book.image = "https://m.media-amazon.com/images/I/514+ORtNKBL._SY445_SX342_ML2_.jpg"

  book.description = <<~TEXT.strip
    Londres, 1872. Phileas Fogg mène une existence réglée avec une
    précision remarquable. Gentleman britannique, membre du prestigieux
    Reform Club, il consacre ses journées à des habitudes immuables.
    Discret, méthodique et impassible, cet homme mystérieux semble
    accorder davantage d'importance à la ponctualité qu'aux imprévus
    de l'existence.

    Sa routine bascule lorsqu'une discussion entre les membres du club
    porte sur les progrès des moyens de transport. Convaincu qu'il est
    désormais possible de parcourir la planète en seulement quatre-vingts
    jours, Fogg engage une importante partie de sa fortune dans un pari
    audacieux. Il quitte Londres presque immédiatement, accompagné de
    son nouveau domestique français, Jean Passepartout, qui espérait
    pourtant trouver auprès de lui une vie paisible.

    Commence alors un périple à travers les continents, au rythme des
    trains, des paquebots et des correspondances. Dans un monde où les
    distances semblent se réduire grâce aux innovations techniques,
    chaque retard menace cependant l'équilibre fragile de leur itinéraire.
    Les voyageurs doivent composer avec des obstacles inattendus,
    des rencontres singulières et des circonstances que les calculs
    les plus rigoureux ne peuvent anticiper.

    Tandis que Fogg conserve son calme face aux difficultés, Passepartout
    apporte à l'aventure sa spontanéité, sa curiosité et son tempérament
    chaleureux. Le contraste entre ces deux personnages donne au récit
    une dimension à la fois humaine et humoristique.

    À travers cette course contre la montre, Jules Verne explore les
    transformations du monde au XIXe siècle, la fascination pour le
    progrès scientifique et les possibilités offertes par les nouveaux
    réseaux de transport. Mais derrière le défi géographique se dessinent
    également des réflexions sur la confiance, la solidarité et les
    limites de la maîtrise humaine face à l'imprévisible.

    Mêlant aventure, humour et découverte, ce grand classique de la
    littérature invite à parcourir un monde en pleine mutation, où
    chaque minute compte et où le voyage possède une valeur qui dépasse
    largement la simple mesure du temps.
  TEXT

  book.metadata = book.metadata.to_h.merge(
    "provenance" => {
      "description" => "seed:editorial"
    }
  )
end


# ------------------------------------------
# Alice au pays des merveilles
# ------------------------------------------

alice = Book.find_or_create_by!(
  title: "Alice au pays des merveilles",
  author: lewis_carroll
) do |book|
  book.awards = nil
  book.publication_year = 1865
  book.page_number = 160

  book.image = "https://m.media-amazon.com/images/I/71f2OUngikL._SY522_.jpg"

  book.description = <<~TEXT.strip
    Par une journée tranquille, Alice s'ennuie auprès de sa sœur
    lorsqu'un étrange lapin blanc attire soudain son attention.
    Vêtu d'un gilet et préoccupé par l'heure, l'animal semble pressé
    de rejoindre une mystérieuse destination. Intriguée par cette
    apparition inhabituelle, la jeune fille décide de le suivre et
    s'engage dans un terrier qui la conduit vers un univers
    extraordinaire.

    Alice découvre un monde où les lois de la réalité ne semblent
    plus avoir cours. Les objets possèdent des propriétés surprenantes,
    les animaux parlent et les situations les plus ordinaires prennent
    des dimensions absurdes. Sa propre taille devient changeante,
    bouleversant ses repères et sa manière d'appréhender ce nouvel
    environnement.

    Au fil de son exploration, elle rencontre des personnages aussi
    fascinants qu'imprévisibles. Un chat au sourire énigmatique, un
    chapelier aux raisonnements déconcertants et une reine autoritaire
    participent à la construction de cet univers singulier. Chacun
    semble obéir à une logique particulière, souvent incompatible
    avec les règles qu'Alice a apprises dans son monde.

    Curieuse, déterminée et parfois impatiente, la jeune héroïne tente
    de comprendre les conventions de cet étrange pays. Ses échanges
    avec ses habitants donnent naissance à des dialogues insolites,
    des jeux de langage et des situations comiques qui remettent
    constamment en question le sens des mots et des comportements.

    Derrière son apparente simplicité, le récit de Lewis Carroll
    explore des thèmes universels comme l'identité, l'enfance,
    l'imagination et la difficulté de trouver sa place dans un monde
    régi par des conventions parfois incompréhensibles. L'auteur
    détourne les règles de la logique et les habitudes de la société
    victorienne pour construire une aventure où l'absurde devient
    une véritable source de réflexion.

    Publié en 1865, ce classique de la littérature britannique mêle
    fantaisie, humour et poésie. Il offre plusieurs niveaux de lecture,
    accessibles aussi bien aux jeunes lecteurs qu'aux adultes, et
    célèbre la curiosité ainsi que la liberté de l'imagination face
    aux certitudes du quotidien.
  TEXT

  book.metadata = book.metadata.to_h.merge(
    "provenance" => {
      "description" => "seed:editorial"
    }
  )
end


# ------------------------------------------
# De l'autre côté du miroir
# ------------------------------------------

miroir = Book.find_or_create_by!(
  title: "De l'autre côté du miroir",
  author: lewis_carroll
) do |book|
  book.awards = nil
  book.publication_year = 1871
  book.page_number = 200

  book.image = "https://www.editions-soleil.fr/sites/default/files/product/9782302055971-001-X.jpeg"

  book.description = <<~TEXT.strip
    Installée dans le salon familial, Alice observe le grand miroir
    qui reflète les objets de la pièce. Elle imagine ce que pourrait
    être le monde situé derrière cette surface familière, où chaque
    élément semble inversé. Lorsque le miroir devient franchissable,
    sa curiosité l'entraîne dans une nouvelle aventure au cœur d'un
    univers aussi mystérieux que déroutant.

    De l'autre côté, Alice découvre un paysage organisé comme un
    immense échiquier. Les chemins, les rivières et les différentes
    régions semblent correspondre aux cases d'une partie d'échecs
    grandeur nature. Invitée à prendre part à cette étrange partie,
    la jeune fille entreprend un parcours au cours duquel chaque
    déplacement obéit à des règles particulières.

    Son exploration la conduit à rencontrer des personnages
    singuliers, parmi lesquels la Reine rouge, la Reine blanche,
    Tweedledum et Tweedledee ainsi que l'énigmatique Humpty Dumpty.
    Leurs conversations mêlent raisonnements paradoxaux, jeux de
    mots et réflexions surprenantes sur le langage, le temps et
    la réalité.

    Dans cet univers inversé, les habitudes du monde ordinaire
    perdent leur sens. Courir ne permet pas nécessairement d'avancer,
    les mots deviennent des objets de discussion et les événements
    semblent parfois défier les règles habituelles de la chronologie.
    Alice doit continuellement adapter sa manière de penser pour
    comprendre les situations auxquelles elle est confrontée.

    À travers cette nouvelle aventure, Lewis Carroll approfondit
    les thèmes déjà présents dans Alice au pays des merveilles.
    L'identité, la logique, les conventions sociales et le pouvoir
    de l'imagination occupent une place centrale dans un récit où
    les certitudes sont constamment remises en question.

    Publié en 1871, ce roman se distingue par sa construction
    originale inspirée du jeu d'échecs et par la richesse de ses
    inventions linguistiques. Entre poésie, humour et réflexion
    philosophique, il propose une exploration ludique des frontières
    entre le rêve et la réalité. L'univers du miroir devient ainsi
    un espace de liberté où les règles peuvent être détournées et
    où les choses les plus familières prennent un sens inattendu.
  TEXT

  book.metadata = book.metadata.to_h.merge(
    "provenance" => {
      "description" => "seed:editorial"
    }
  )
end


# ==========================================
# 5. USERS_BOOKS
# ==========================================

puts "Creating users_books..."

[lucas, emma].each do |user|
  [tour_du_monde, alice, miroir].each do |book|
    UsersBook.find_or_create_by!(
      user: user,
      book: book
    )
  end
end


# ==========================================
# 6. BOOK_GENRES
# ==========================================

puts "Creating book_genres..."

[aventure, classique].each do |genre|
  BookGenre.find_or_create_by!(
    genre: genre,
    book: tour_du_monde
  )
end

[fantastique, classique, jeunesse].each do |genre|
  BookGenre.find_or_create_by!(
    genre: genre,
    book: alice
  )
end

[fantastique, classique, jeunesse].each do |genre|
  BookGenre.find_or_create_by!(
    genre: genre,
    book: miroir
  )
end


# ==========================================
# 7. SEED SUMMARY
# ==========================================

puts "Seeds completed!"
puts "#{User.count} users in database"
puts "#{Author.count} authors in database"
puts "#{Genre.count} genres in database"
puts "#{Book.count} books in database"
puts "#{UsersBook.count} users_books in database"
puts "#{BookGenre.count} book_genres in database"

puts ""
puts "Book descriptions:"

[tour_du_monde, alice, miroir].each do |book|
  puts "#{book.title} : #{book.description.to_s.split.size} words"
end
                        