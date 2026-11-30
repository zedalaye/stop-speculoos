module Admin
  # Photos signalées, et retrait immédiat d'une photo.
  class PhotosController < ApplicationController
    before_action :require_admin

    def index
      @reports = PhotoReport.order(:created_at, :id).limit(ModerationQueue::PAGE_SIZE)
        .includes(photo: [ :blob, { record: [ :user, :restaurant ] } ])
    end

    # La visite garde son état : le reste a été relu.
    def destroy
      photo = visit_photos.find(params[:id])
      visit = Visit.find(photo.record_id)
      visit.with_lock do # visite supprimée, ou photo retirée, entre-temps : 404
        photo.reload.destroy!
        ModerationAction.record!("remove_photo", visit, admin: current_user)
      end
      redirect_back_or_to admin_photos_path, status: :see_other, notice: t("admin.photos.destroy.done")
    end

    def keep
      photo = visit_photos.find(params[:id])
      PhotoReport.transaction do
        kept = PhotoReport.where(photo: photo).delete_all.positive?
        ModerationAction.record!("keep_photo", photo.record, admin: current_user) if kept
      end
      redirect_to admin_photos_path, status: :see_other, notice: t("admin.photos.keep.done")
    end

    private

    def visit_photos
      ActiveStorage::Attachment.where(record_type: "Visit", name: "photos")
    end
  end
end
