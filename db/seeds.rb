
# ==========================================
# 0. CLEANING DATABASE
# ==========================================

# Roman 2.0 : vocabulaire du Knowledge Graph (idempotent, jamais supprimé)
load Rails.root.join("db/seeds/predicates.rb")

# Roman 2.0 : les corpus et graphes sont immuables (triggers PostgreSQL). Un livre qui a un corpus
# ne peut pas être supprimé : le nettoyage ci-dessous échouerait. On s'arrête avec un message clair.
if CorpusVersion.exists?
  abort "Seeds interrompus : au moins un livre a un corpus Roman 2.0 (données immuables). " \
        "Pour repartir de zéro : bin/rails db:reset (le PDF devra être retraité, appels IA payants)."
end

puts "Cleaning database..."

UsersBook.destroy_all
BookGenre.destroy_all
Book.destroy_all
Author.destroy_all
Genre.destroy_all
User.destroy_all

puts "Database cleaned!"


# ==========================================
# 1. USERS
# ==========================================

puts "Creating users..."

lucas = User.create!(
  first_name: "Lucas",
  last_name: "Martin",
  email: "lucas@example.com",
  password: "password123",
  language: "fr"
)

emma = User.create!(
  first_name: "Emma",
  last_name: "Dubois",
  email: "emma@example.com",
  password: "password456",
  language: "fr",
  admin: true
)


# ==========================================
# 2. AUTHORS
# ==========================================

puts "Creating authors..."

jules_verne = Author.create!(
  first_name: "Jules",
  last_name: "Verne",
  bio: "Écrivain français né en 1828 et mort en 1905.
  Célèbre pour ses romans d'aventure et
  d'anticipation scientifique."
)

lewis_carroll = Author.create!(
  first_name: "Lewis",
  last_name: "Carroll",
  bio: "Écrivain et mathématicien britannique né
  en 1832 et mort en 1898. De son vrai nom
  Charles Lutwidge Dodgson, il est connu
  pour ses récits imaginaires et absurdes."
)


# ==========================================
# 3. GENRES
# ==========================================

puts "Creating genres..."

aventure = Genre.create!(name: "Aventure")
fantastique = Genre.create!(name: "Fantastique")
classique = Genre.create!(name: "Classique")
jeunesse = Genre.create!(name: "Jeunesse")


# ==========================================
# 4. BOOKS
# ==========================================

puts "Creating books..."

tour_du_monde = Book.create!(
  title: "Le Tour du monde en quatre-vingts jours",
  awards: nil,
  description: "Phileas Fogg, un gentleman britannique,
  fait le pari de réaliser le tour du monde
  en quatre-vingts jours. Accompagné de son
  fidèle domestique Passepartout, il traverse
  plusieurs continents et affronte de
  nombreux obstacles.",
  publication_year: 1873,
  page_number: 320,
  author: jules_verne,
  image: "https://m.media-amazon.com/images/I/514+ORtNKBL._SY445_SX342_ML2_.jpg"
)

alice = Book.create!(
  title: "Alice au pays des merveilles",
  awards: nil,
  description: "Alice, une jeune fille curieuse, suit
  un lapin blanc et tombe dans un terrier.
  Elle découvre un monde fantastique peuplé
  de personnages étranges, où la logique
  et les règles habituelles sont bouleversées.",
  publication_year: 1865,
  page_number: 160,
  author: lewis_carroll,
  image: "https://m.media-amazon.com/images/I/71f2OUngikL._SY522_.jpg"

)

miroir = Book.create!(
  title: "De l'autre côté du miroir",
  awards: nil,
  description: "Alice traverse le miroir de son salon et
  découvre un monde inversé, organisé comme
  une immense partie d'échecs. Elle y rencontre
  la Reine rouge, Tweedledum et Tweedledee
  ou encore Humpty Dumpty, dans l'espoir
  de devenir reine à son tour.",
  publication_year: 1871,
  page_number: 200,
  author: lewis_carroll,
  image: "https://www.editions-soleil.fr/sites/default/files/product/9782302055971-001-X.jpeg"
)


# ==========================================
# 5. USERS_BOOKS
# ==========================================

puts "Creating users_books..."

UsersBook.create!(
  user: lucas,
  book: tour_du_monde
)

UsersBook.create!(
  user: lucas,
  book: alice
)

UsersBook.create!(
  user: emma,
  book: tour_du_monde
)

UsersBook.create!(
  user: emma,
  book: alice
)

UsersBook.create!(
  user: lucas,
  book: miroir
)
UsersBook.create!(
  user: emma,
  book: miroir
)



# ==========================================
# 6. BOOK_GENRES
# ==========================================

puts "Creating book_genres..."

BookGenre.create!(
  genre: aventure,
  book: tour_du_monde
)

BookGenre.create!(
  genre: classique,
  book: tour_du_monde
)

BookGenre.create!(
  genre: fantastique,
  book: alice
)

BookGenre.create!(
  genre: classique,
  book: alice
)

BookGenre.create!(
  genre: jeunesse,
  book: alice
)


# ==========================================
# 7. SEED SUMMARY
# ==========================================

puts "Seeds completed!"
puts "#{User.count} users created"
puts "#{Author.count} authors created"
puts "#{Genre.count} genres created"
puts "#{Book.count} books created"
puts "#{UsersBook.count} users_books created"
puts "#{BookGenre.count} book_genres created"
