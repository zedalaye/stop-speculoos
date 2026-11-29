# Équipes, et notes des visites. Les anciennes visites n'ont ni équipe ni réponses : elles
# restent publiées, mais ne comptent pas dans les notes.
class AddTeamsAndRatings < ActiveRecord::Migration[8.1]
  RATINGS = %i[accompaniment_rating enthusiasm atmosphere welcome attentiveness ending].freeze

  def up
    add_column :users, :team, :string
    add_column :users, :team_chosen_at, :datetime

    add_column :visits, :team, :string
    add_column :visits, :accompaniment, :string
    RATINGS.each { |rating| add_column :visits, rating, :integer, limit: 2 }

    # En SQL : updated_at, donc la décision d'un admin en cours de relecture, ne change pas.
    execute "UPDATE visits SET accompaniment = CASE WHEN has_speculoos THEN 'speculoos' ELSE 'other' END"
    change_column_null :visits, :accompaniment, false
    remove_column :visits, :has_speculoos
  end

  def down
    add_column :visits, :has_speculoos, :boolean
    execute "UPDATE visits SET has_speculoos = (accompaniment = 'speculoos')"
    change_column_null :visits, :has_speculoos, false

    remove_columns :visits, :team, :accompaniment, *RATINGS
    remove_columns :users, :team, :team_chosen_at
  end
end
