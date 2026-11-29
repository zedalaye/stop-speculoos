# Dès qu'une photo n'est plus rattachée à une visite (photo retirée, visite, compte ou
# restaurant supprimé), ses fichiers sont supprimés. PurgeOrphanPhotosJob rattrape le reste.
ActiveSupport.on_load(:active_storage_attachment) do
  after_destroy_commit -> { PurgePhotoJob.perform_later(blob_id) }, if: -> { record_type == "Visit" }
end
