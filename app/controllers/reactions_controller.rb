# Réaction de la personne connectée à une visite ou à un restaurant. PUT et DELETE disent
# le résultat voulu : un double clic, ou une page ancienne, ne l'inverse pas.
class ReactionsController < ApplicationController
  before_action :require_authentication

  rate_limit to: 30, within: 1.minute, by: -> { current_user.id }, with: :too_many_requests

  before_action :set_reactable

  def update
    emoji = text_param(params[:emoji])
    return head :unprocessable_entity unless Reaction::ALLOWED_EMOJIS.include?(emoji)

    Reaction.set(@reactable, current_user, emoji)
    respond
  end

  def destroy
    Reaction.unset(@reactable, current_user, text_param(params[:emoji]))
    respond
  end

  private

  # Introuvable aussi si l'on ne peut pas y réagir.
  def set_reactable
    reactables, id = params[:visit_id] ? [ Visit, params[:visit_id] ] : [ Restaurant, params[:restaurant_id] ]
    @reactable = reactables.visible_to(current_user).find(id)
    raise ActiveRecord::RecordNotFound unless @reactable.accepts_reaction_from?(current_user)
  end

  # morph : garde le bouton en place, donc le focus au clavier.
  def respond
    respond_to do |format|
      format.turbo_stream do
        tally = Reaction::Tally.new(@reactable, current_user)
        render turbo_stream: turbo_stream.replace(helpers.dom_id(@reactable, :reactions),
          partial: "reactions/reactions", locals: { reactable: @reactable, tally: tally }, method: :morph)
      end
      format.html { redirect_back_or_to @reactable, status: :see_other }
    end
  end
end
