# Photo signalée, à revoir par un admin. Sans motif, et une seule fois par photo : c'est la
# photo qu'on revoit. Disparaît avec la photo, ou quand un admin choisit de la garder.
class PhotoReport < ApplicationRecord
  belongs_to :photo, class_name: "ActiveStorage::Attachment"
  belongs_to :user, optional: true # première personne à signaler, si elle était connectée

  after_create_commit -> { PhotoReportsAlertJob.perform_later }

  # Introuvable si la photo, ou le compte, vient d'être supprimé.
  def self.report(photo, user)
    create_or_find_by!(photo: photo) { |report| report.user = user }
  rescue ActiveRecord::InvalidForeignKey
    raise ActiveRecord::RecordNotFound
  end
end
