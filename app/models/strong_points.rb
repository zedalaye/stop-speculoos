# Points forts d'un restaurant (« Ici, on fond pour ») : les questions sur le soin les
# mieux notées, toutes équipes confondues. Le biscuit n'en est jamais un.
class StrongPoints
  MIN_ANSWERS = 3 # réponses à la question, sans « Je ne sais pas »
  MIN_SCORE = 7 # sur 10
  MAX = 2

  # Points forts des restaurants publiés, par identifiant de restaurant, en une requête.
  # Les visites qui comptent sont celles de Match : pour chaque personne, sa dernière.
  def self.for(restaurants)
    ids = restaurants.select(&:published?).map(&:id)
    latest = Visit.counted.where(restaurant_id: ids).select("DISTINCT ON (visits.restaurant_id, visits.user_id) visits.*")
      .order(:restaurant_id, :user_id, created_at: :desc, id: :desc)
    columns = Scoring::QUESTIONS.flat_map { |question| [ Visit.arel_table[question].count, Visit.arel_table[question].sum ] }
    rows = Visit.from(latest, :visits).group(:restaurant_id).pluck(:restaurant_id, *columns)
    totals = rows.to_h { |restaurant_id, *values| [ restaurant_id, values.each_slice(2).to_a ] }

    ids.index_with { |id| best(totals.fetch(id, [])) }
  end

  # totals : [nombre de réponses, somme] de chaque question, dans l'ordre de Scoring.
  # Calcul exact ; à égalité, l'ordre des questions.
  def self.best(totals)
    averages = Scoring::QUESTIONS.zip(totals).filter_map do |question, (count, sum)|
      next if count.to_i < MIN_ANSWERS

      average = Rational(sum * 10, count * (Scoring::ANSWERS.size - 1))
      [ question, average ] if average >= MIN_SCORE
    end
    averages.each_with_index.sort_by { |(_, average), index| [ -average, index ] }.first(MAX).map { |(question, _), _| question }
  end
end
