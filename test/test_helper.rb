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
  # Compte connecté d'après le cookie de session, ou nil.
  def signed_in_user
    UserSession.resume(session[:user_session])&.user
  end

  def sign_in_as(user, password: FIXTURE_PASSWORD)
    post sign_in_path, params: { email: user.email, password: password }
    assert_equal user, signed_in_user, "la connexion de #{user.username} a échoué"
  end
end

module RateLimitHelper
  # L'environnement de test n'a pas de cache : on compte dans un cache en mémoire.
  def with_rate_limit_store
    memory = ActiveSupport::Cache::MemoryStore.new
    store = ApplicationController.cache_store
    store.define_singleton_method(:increment) { |*args, **options| memory.increment(*args, **options) }
    yield
  ensure
    store.singleton_class.remove_method(:increment)
  end
end

class ActionDispatch::IntegrationTest
  include RateLimitHelper
  include SignInHelper
end
