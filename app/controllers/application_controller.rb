class ApplicationController < ActionController::Base
  before_action :authenticate_user!
  # on active Pundit dans tous les contrôleurs
  include Pundit::Authorization
  before_action :configure_permitted_parameters, if: :devise_controller?

  # Pundit : si Pundit refuse l’accès, appelle ma méthode user_not_authorized
  rescue_from Pundit::NotAuthorizedError, with: :user_not_authorized

  protected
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
