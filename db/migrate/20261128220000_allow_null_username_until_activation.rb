# Le pseudo se choisit désormais à l'activation du compte.
class AllowNullUsernameUntilActivation < ActiveRecord::Migration[8.1]
  def change
    change_column_null :users, :username, true
  end
end
