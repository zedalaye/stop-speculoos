# Pour les admins : déplace une visite vers un autre restaurant (visite mise dans le mauvais), ou
# toutes celles d'un restaurant en double, qui est ensuite supprimé (fusion). Tout dans une
# transaction, et journalisé. Rien n'est fait si un compte a déjà une visite le même jour dans
# le restaurant d'arrivée (une par compte, restaurant et jour : conflicts les donne), ni vers
# un restaurant refusé. Les visites gardent leur état : une refusée le reste.
class VisitMove
  # Visites déplacées dont l'auteur a déjà une visite ce jour-là dans le restaurant d'arrivée.
  attr_reader :conflicts

  def initialize(target, admin:)
    @target = target
    @admin = admin
    @conflicts = []
  end

  # :done, :conflict, :changed (visite modifiée depuis l'affichage, version) ou :same_restaurant.
  def move(visit, version:)
    Visit.transaction do
      visit.lock! # les visites avant leur restaurant, comme partout
      next :changed unless visit.review_version == version
      next :same_restaurant if visit.restaurant_id == @target.id

      lock_restaurants(visit.restaurant_id)
      next :rejected_target if @target.rejected?

      move_all([ visit ]) || raise(ActiveRecord::Rollback)
      :done
    end || :conflict
  end

  # Toutes les visites de source, quel que soit leur état, puis source est supprimé. Son lieu
  # Google passe au restaurant d'arrivée s'il n'en a pas : le lieu reste reconnu.
  def merge(source, version:)
    Restaurant.transaction do
      visits = source.visits.order(:id).lock.to_a
      lock_restaurants(source.id)
      next :changed unless source.reload.review_version == version
      next :same_restaurant if source.id == @target.id
      next :rejected_target if @target.rejected?
      # Une visite ajoutée entre-temps : la fusion ne la verrait pas.
      next :changed if source.visits.where.not(id: visits.map(&:id)).exists?

      move_all(visits) || raise(ActiveRecord::Rollback)
      source.visits.reset
      source.destroy!
      @target.update!(google_place_id: source.google_place_id) if source.google_place_id && !@target.google_place_id
      ModerationAction.record!("merge", source, admin: @admin)
      :done
    end || :conflict
  end

  private

  # Par identifiant croissant : deux fusions croisées s'attendent sans se bloquer.
  def lock_restaurants(*others)
    Restaurant.where(id: [ @target.id, *others ]).order(:id).lock.load
    @target.reload
  end

  def move_all(visits)
    @conflicts = conflicting(visits)
    return false if @conflicts.any?

    visits.each do |visit|
      visit.update!(restaurant: @target)
      ModerationAction.record!("move", visit, admin: @admin)
    end
    Visit.replace_older_after_move(visits.filter_map(&:user_id), @target)
    true
  rescue ActiveRecord::RecordNotUnique
    # Une visite du même jour, enregistrée à l'instant dans le restaurant d'arrivée.
    @conflicts = visits.select(&:user_id)
    false
  end

  def conflicting(visits)
    dated = visits.select { |visit| visit.user_id && visit.visited_on }
    return [] if dated.empty?

    taken = Visit.where(restaurant_id: @target.id, user_id: dated.map(&:user_id)).where.not(id: dated.map(&:id))
      .pluck(:user_id, :visited_on)
    dated.select { |visit| taken.include?([ visit.user_id, visit.visited_on ]) }
  end
end
