class Reaction < ApplicationRecord
  belongs_to :reactable, polymorphic: true
  belongs_to :user

  ALLOWED_EMOJIS = %w[👍 ❤️ 😄 😮 😢 😡].freeze

  validates :emoji, presence: true, inclusion: { in: ALLOWED_EMOJIS }
  validates :user_id, uniqueness: { scope: [ :reactable_type, :reactable_id ], message: "can only react once per item" }
end
