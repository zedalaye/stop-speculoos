# Supprime chaque jour (config/recurring.yml) les visites sans compte refusées depuis plus de
# Visit::REJECTED_GUEST_RETENTION : personne ne peut les modifier ni les renvoyer. Leurs
# photos partent avec elles : leurs fichiers sont supprimés par PurgePhotoJob
# (config/initializers/photo_purge.rb).
class PurgeRejectedGuestVisitsJob < ApplicationJob
  def perform
    visits = Visit.guest.rejected_before(Visit::REJECTED_GUEST_RETENTION.ago)
    count = 0
    visits.find_each do |visit|
      visit.with_lock do
        # Validée entre-temps : gardée.
        next unless visit.rejected? && visit.rejected_at < Visit::REJECTED_GUEST_RETENTION.ago

        visit.destroy!
        count += 1
      end
    end
    Rails.logger.info("[visites] #{count} visite(s) sans compte refusée(s) supprimée(s)")
  end
end
