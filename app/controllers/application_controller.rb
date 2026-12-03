class ApplicationController < ActionController::Base
  before_action :authenticate_user!
  before_action :configure_permitted_parameters, if: :devise_controller?
  protected
  # Devise n'accepte par défaut que l'e-mail et le mot de passe.
  # On autorise aussi prénom, nom et langue quand on crée un compte.
  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up, keys: [:first_name, :last_name, :language])
  end
end
