module Admin
  class VisitsController < ApplicationController
    include ModerationQueue

    private

    def moderated_model
      Visit
    end

    def included_associations
      [ :user, :restaurant, { photos_attachments: :blob } ]
    end
  end
end
