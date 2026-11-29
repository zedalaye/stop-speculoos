# Supprime chaque jour les comptes jamais activés (config/recurring.yml).
class PurgeUnactivatedAccountsJob < ApplicationJob
  def perform
    count = User.abandoned.delete_all
    Rails.logger.info("[comptes] #{count} compte(s) jamais activé(s) supprimé(s)")
  end
end
