# Signaler une photo qu'on voit, avec ou sans compte.
class PhotoReportsController < ApplicationController
  rate_limit to: 10, within: 1.hour, by: -> { client_network }, with: :too_many_requests

  def create
    visit = Visit.visible_to(current_user).find(params[:visit_id])
    PhotoReport.report(visit.photos_attachments.find(params[:id]), current_user)
    redirect_to visit, status: :see_other, notice: t("photo_reports.created")
  end
end
