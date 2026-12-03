require "test_helper"

# Page provisoire /sandpit : réservée aux utilisateurs connectés, charge l'application React compilée.
class SandpitTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  test "sans session : redirection vers la connexion" do
    get "/sandpit"
    assert_redirected_to new_user_session_path
  end

  test "connecté : page autonome qui charge l'application compilée (ou indique comment la compiler)" do
    sign_in User.create!(email: "sandpit-#{SecureRandom.hex(3)}@example.com", password: "password123")
    get "/sandpit"
    assert_response :success
    if Rails.root.join("public/sandpit_assets/sandpit.js").exist?
      assert_select "div#root"
      assert_select "script[type=module][src^='/sandpit_assets/sandpit.js']"
    else
      assert_match "npm run build", response.body
    end
  end
end
