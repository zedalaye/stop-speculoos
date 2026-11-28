require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  test "affiche le formulaire d'inscription" do
    get sign_up_path
    assert_response :success
    assert_select "form[action=?]", sign_up_path
  end

  test "inscription : compte non activé et e-mail d'activation envoyé" do
    assert_difference -> { User.count } do
      assert_enqueued_email_with UserMailer, :activation, args: ->(args) { args.first.email == "dora@example.com" } do
        post sign_up_path, params: { user: { email: "dora@example.com", username: "dora" } }
      end
    end
    assert_redirected_to root_path
    assert_not User.find_by!(email: "dora@example.com").activated?
    assert_nil session[:user_id]
  end

  test "inscription invalide : formulaire réaffiché" do
    assert_no_difference -> { User.count } do
      post sign_up_path, params: { user: { email: "alice@example.com", username: "x" } }
    end
    assert_response :unprocessable_entity
  end

  test "l'inscription ne permet pas de choisir activated_at" do
    post sign_up_path, params: { user: { email: "eve@example.com", username: "eve", activated_at: Time.current } }
    assert_not User.find_by!(email: "eve@example.com").activated?
  end
end
