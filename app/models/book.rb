class Book < ApplicationRecord
  belongs_to :author

  # Roman 2.0 : corpus versionnés (PDF découpé, embeddings) et graphes de connaissances.
  # Un livre qui a un corpus ne peut pas être supprimé : ces données sont immuables (triggers PostgreSQL).
  has_many :corpus_versions, -> { order(:version) }, dependent: :restrict_with_error
  has_many :graph_versions
  has_one :active_graph_version, -> { where(activation_state: "active") }, class_name: "GraphVersion"
  # Narrative Backbone (fiches personnages, puis structure narrative) : un seul actif par livre.
  has_many :narrative_backbones
  has_one :active_narrative_backbone, -> { where(activation_state: "active") }, class_name: "NarrativeBackbone"

  has_many :chats, dependent: :destroy

  # Demandes de suppression : elles gardent le titre et l'auteur, et book_id passe à NULL quand le livre est supprimé.
  has_many :deletion_requests, dependent: :nullify

  # Import automatique : illustration de la 1re page du PDF, couverture de repli si Open Library n'en a pas
  # (Roman::Catalog::PdfCover). Active Storage : aucune colonne ajoutée. Service « covers » : Cloudinary en
  # production (config/storage.yml). Supprimée après l'enrichissement si elle n'est pas la couverture retenue.
  has_one_attached :pdf_cover, service: :covers
  has_one_attached :custom_cover, service: :covers

  has_many :users_books, dependent: :destroy
  has_many :users, through: :users_books

  has_many :book_genres, dependent: :destroy
  has_many :genres, through: :book_genres

  validates :title, presence: true

  # Import automatique (Roman::PdfBookImport) : le livre reste « en cours de traitement » tant que sa fiche
  # n'est pas complète ET que son pipeline n'est pas terminé (Roman::Catalog::BookSheet). Pendant ce temps,
  # seuls les lecteurs qui l'ont dans leur bibliothèque (son importateur) le voient.
  scope :visible_to, lambda { |user|
    where("books.metadata -> 'import' ->> 'state' IS DISTINCT FROM 'processing'")
      .or(where(id: UsersBook.where(user_id: user&.id).select(:book_id)))
  }

  def importing? = metadata.dig("import", "state") == "processing"
end
