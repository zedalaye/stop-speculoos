# Supprime une photo qui n'appartient plus à aucune visite : d'abord ses fichiers et ceux
# de ses variantes, ensuite les lignes en base. Si le stockage échoue, la base sait donc
# encore quoi supprimer.
class PurgePhotoJob < ApplicationJob
  retry_on StandardError, wait: :polynomially_longer, attempts: 10

  def perform(blob_id)
    blob = ActiveStorage::Blob.unattached.find_by(id: blob_id)
    return unless blob

    [ blob, *blob.variant_records.filter_map { |record| record.image.blob } ].each(&:delete)
    blob.purge
  end
end
