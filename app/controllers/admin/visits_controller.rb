module Admin
  class VisitsController < ApplicationController
    include ModerationQueue

    def index
      super
      @sharing_photos = Visit.sharing_photos(@records)
    end

    private

    def moderated_model
      Visit
    end

    def included_associations
      [ :user, :restaurant, { photos_attachments: :blob } ]
    end
  end
end
