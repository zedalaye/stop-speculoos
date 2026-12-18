module Admin
  # Visites et restaurants refusés, les plus récents d'abord, tant qu'ils ne sont pas supprimés
  # (seules les visites sans compte le sont, REJECTED_GUEST_RETENTION après leur refus). Un
  # admin peut les remettre en attente, ou les déplacer et les fusionner avant.
  class RejectedController < ApplicationController
    before_action :require_admin

    def index
      @visits = Visit.where.not(rejected_at: nil).order(rejected_at: :desc, id: :desc).limit(ModerationQueue::PAGE_SIZE)
        .includes(:user, { restaurant: :user }, { photos_attachments: :blob })
      @restaurants = Restaurant.where.not(rejected_at: nil).order(rejected_at: :desc, id: :desc).limit(ModerationQueue::PAGE_SIZE)
        .includes(:user)
      @visits_counts = Visit.where(restaurant_id: @restaurants.map(&:id)).group(:restaurant_id).count
    end
  end
end
