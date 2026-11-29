# Rattrape chaque jour (config/recurring.yml) les photos dont la suppression n'a pas
# abouti : envoi interrompu, stockage en panne, job perdu, visite effacée sans callbacks.
class PurgeOrphanPhotosJob < ApplicationJob
  # Une photo est stockée juste avant d'être rattachée à sa visite.
  GRACE_PERIOD = 1.day

  def perform
    ActiveStorage::Attachment.where(record_type: "Visit").where.not(record_id: Visit.select(:id)).delete_all

    orphans = ActiveStorage::Blob.unattached.where(created_at: ...GRACE_PERIOD.ago).ids
    orphans.each { |id| PurgePhotoJob.perform_later(id) }
    Rails.logger.info("[photos] #{orphans.size} photo(s) orpheline(s) à supprimer")
  end
end
