# La réaction « en colère » est retirée de l'application : les réactions existantes sont
# supprimées. Les autres ne changent pas.
class DeleteAngerReactions < ActiveRecord::Migration[8.1]
  def up
    execute "DELETE FROM reactions WHERE emoji = '😡'"
  end

  # Les réactions supprimées ne reviennent pas ; le schéma n'a pas changé.
  def down
  end
end
