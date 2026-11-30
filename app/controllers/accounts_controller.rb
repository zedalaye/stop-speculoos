# « Mon compte ». Ses formulaires ont chacun leur contrôleur, et réaffichent cette page en
# cas d'erreur.
class AccountsController < ApplicationController
  before_action :require_authentication

  def show
  end
end
