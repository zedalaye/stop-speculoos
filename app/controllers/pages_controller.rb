class PagesController < ApplicationController
  def rules
  end

  def legal_notice
  end

  def privacy
  end

  private

  # Les règles et les pages légales s'ouvrent aussi avec un vieux navigateur.
  def readable_by_any_browser?
    true
  end
end
