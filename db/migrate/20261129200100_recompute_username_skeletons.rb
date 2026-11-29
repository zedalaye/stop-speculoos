# Nouveau squelette des pseudos (app/models/username.rb). Seule username_skeleton change :
# aucun pseudo, aucune date. Si des comptes existants se ressemblent désormais, le plus ancien
# garde le squelette et les autres restent sans : rien d'autre ne change pour eux.
class RecomputeUsernameSkeletons < ActiveRecord::Migration[8.1]
  class MigrationUser < ActiveRecord::Base
    self.table_name = "users"
  end

  OLD_LOOKALIKES = { "0" => "o", "1" => "l" }.freeze
  NEW_LOOKALIKES = { "0" => "o", "1" => "l", "i" => "l", "m" => "rn", "w" => "vv" }.freeze

  def up
    recompute(NEW_LOOKALIKES)
  end

  def down
    recompute(OLD_LOOKALIKES)
  end

  private

  # La table est verrouillée en écriture (pas en lecture) pendant le calcul, très court. Les
  # squelettes sont d'abord vidés : un nouveau peut être l'ancien d'un autre compte.
  def recompute(lookalikes)
    execute "LOCK TABLE users IN SHARE ROW EXCLUSIVE MODE"
    execute "UPDATE users SET username_skeleton = NULL WHERE username_skeleton IS NOT NULL"

    taken = Set.new
    collisions = 0
    MigrationUser.where.not(username: nil).order(:id).pluck(:id, :username).each do |id, username|
      skeleton = skeleton(username, lookalikes)
      next if skeleton.empty?
      next collisions += 1 unless taken.add?(skeleton)

      MigrationUser.where(id: id).update_all(username_skeleton: skeleton)
    end
    say "#{collisions} compte(s) sans squelette, car trop proches d'un compte plus ancien (pseudos inchangés)."
  end

  # Copie de Username.skeleton : la migration ne dépend pas du code de l'application.
  def skeleton(username, lookalikes)
    letters = { "æ" => "ae", "œ" => "oe", "ø" => "o", "ł" => "l", "đ" => "d", "ß" => "ss" }
    normalized = username.unicode_normalize(:nfkc).tr("’", "'").downcase
    folded = normalized.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").gsub(/[#{letters.keys.join}]/, letters)
    folded.delete("- _.'").gsub(/[#{lookalikes.keys.join}]/, lookalikes)
  end
end
