class Author < ApplicationRecord
  UNKNOWN = "Auteur inconnu".freeze

  has_many :books, dependent: :destroy

  # Auteur retrouvé par son nom complet (casse et accents ignorés), sinon créé.
  # « J.R.R. Tolkien » -> prénom « J.R.R. », nom « Tolkien ». Nom vide -> « Auteur inconnu ».
  def self.find_or_create_by_full_name!(full_name)
    first_name, last_name = Roman::Catalog::Text.split_name(full_name)
    return find_or_create_by!(first_name: nil, last_name: UNKNOWN) if last_name.blank?

    key = Roman::Catalog::Text.normalize("#{first_name} #{last_name}")
    where("lower(last_name) = ?", last_name.downcase).find { |author| Roman::Catalog::Text.normalize(author.full_name) == key } ||
      create!(first_name: first_name, last_name: last_name)
  end

  def full_name = [first_name, last_name].compact_blank.join(" ")

  def unknown? = last_name == UNKNOWN && first_name.blank?
end
