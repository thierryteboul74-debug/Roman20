# Livres du Catalogue.
# Supprimer définitivement un livre (Catalogue + base, pour tous les lecteurs) est réservé aux administrateurs.
class BookPolicy < ApplicationPolicy
  def update_cover?
    user.present?
  end

  def update?
    user&.admin? || false
  end

  def destroy?
    user&.admin? || false
  end

  # Abandonner un import qui n'a pas abouti (PDF scanné, analyse interrompue) : l'administrateur, ou le lecteur
  # qui l'a importé tant que le livre n'est pas au Catalogue (état « processing », invisible des autres) et
  # qu'il est son seul lecteur. Le contrôleur vérifie en plus que l'analyse est bien arrêtée.
  def discard_import?
    return false unless user && record.importing?
    return true if user.admin?

    uploaded_by_user? &&
      !record.users_books.where.not(user_id: user.id).exists?
  end

  # Demander la suppression : seulement le lecteur qui a chargé le livre (hors administrateur, qui supprime directement).
  def request_deletion?
    user.present? && !user.admin? && uploaded_by_user?
  end

  private

  # Le chargeur est mémorisé à l'import dans metadata["import"]["by_user_id"] (Roman::PdfBookImport).
  def uploaded_by_user?
    record.metadata.dig("import", "by_user_id") == user.id
  end
end
