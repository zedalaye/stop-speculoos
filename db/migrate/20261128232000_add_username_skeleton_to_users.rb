# Deux pseudos trop ressemblants ont le même squelette (app/models/username.rb).
class AddUsernameSkeletonToUsers < ActiveRecord::Migration[8.1]
  class MigrationUser < ActiveRecord::Base
    self.table_name = "users"
  end

  def up
    add_column :users, :username_skeleton, :string
    add_index :users, :username_skeleton, unique: true

    # Comptes existants : en cas de ressemblance, le plus ancien garde le squelette et
    # les autres restent sans, donc inchangés.
    MigrationUser.where.not(username: nil).order(:id).each do |user|
      skeleton = skeleton(user.username)
      next if skeleton.empty? || MigrationUser.exists?(username_skeleton: skeleton)

      user.update_columns(username_skeleton: skeleton)
    end
  end

  def down
    remove_column :users, :username_skeleton
  end

  private

  # Copie de Username.skeleton : la migration ne dépend pas du code de l'application.
  def skeleton(username)
    letters = { "æ" => "ae", "œ" => "oe", "ø" => "o", "ł" => "l", "đ" => "d", "ß" => "ss" }
    normalized = username.unicode_normalize(:nfkc).tr("’", "'").downcase
    folded = normalized.unicode_normalize(:nfd).gsub(/\p{Mn}/, "").gsub(/[#{letters.keys.join}]/, letters)
    folded.delete("- _.'").gsub(/[01]/, "0" => "o", "1" => "l")
  end
end
