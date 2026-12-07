class ApplicationController < ActionController::Base
  before_action :authenticate_user!
  # on active Pundit dans tous les contrôleurs
  include Pundit::Authorization
  before_action :configure_permitted_parameters, if: :devise_controller?

  # Pundit : si Pundit refuse l’accès, appelle ma méthode user_not_authorized
  rescue_from Pundit::NotAuthorizedError, with: :user_not_authorized

  # Mon univers : le livre actif, rappelé dans la navigation (couverture, Chat, Explorer, What If).
  # Aucune colonne en base : le dernier univers ouvert est mémorisé dans la session.
  helper_method :universe_book

  protected

  # À appeler par les pages d'un univers (accueil, chat, graphe) : ce livre devient le livre actif
  def enter_universe(book)
    session[:universe_book_id] = book.id
    @universe_book = book
  end

  # Livre actif : celui de la page en cours, sinon le dernier univers ouvert (s'il est toujours visible)
  def universe_book
    return @universe_book if defined?(@universe_book)
    return @universe_book = nil unless user_signed_in? && session[:universe_book_id]

    @universe_book = Book.visible_to(current_user).includes(:author).find_by(id: session[:universe_book_id])
  end
  # Devise n'accepte par défaut que l'e-mail et le mot de passe.
  # On autorise aussi prénom, nom et langue quand on crée un compte.
  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up, keys: [:first_name, :last_name, :language])
  end

  def user_not_authorized
    #  prépare le message ("Cette page est réservée aux administrateurs.") et renvoie à l’accueil
    flash[:alert] = "Cette page est réservée aux administrateurs."
    redirect_to(root_path)
  end
end
