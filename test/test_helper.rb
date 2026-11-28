ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Lance les tests en parallèle (une base PostgreSQL par processus).
    parallelize(workers: :number_of_processors)

    # Charge toutes les fixtures de test/fixtures/*.yml, dans l'ordre alphabétique.
    fixtures :all
  end
end

# Mot de passe commun à tous les comptes activés des fixtures (test/fixtures/users.yml).
FIXTURE_PASSWORD = "cafe-sans-speculoos".freeze

module SignInHelper
  def sign_in_as(user, password: FIXTURE_PASSWORD)
    post sign_in_path, params: { email: user.email, password: password }
    assert_equal user.id, session[:user_id], "la connexion de #{user.username} a échoué"
  end
end

class ActionDispatch::IntegrationTest
  include SignInHelper
end
