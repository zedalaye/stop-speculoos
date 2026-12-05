require "test_helper"

# Contenus en attente par compte, et renvois après un refus.
class PendingLimitTest < ActiveSupport::TestCase
  MAX = Moderatable::MAX_PENDING
  FULL = "Tu as déjà 10 visites et restaurants en attente de modération : attends une décision avant d'en envoyer d'autres.".freeze

  setup do
    @alice = users(:alice) # un restaurant en attente
    @approved = visits(:petit_cafe_alice)
    add_photo_record(@approved)
  end

  test "visites et restaurants en attente comptent ensemble, une décision libère une place" do
    require_vips
    fill_queue(MAX - 3) # avec le restaurant d'Alice en attente
    assert restaurant.submit(new_photos: [ upload ]) # le restaurant et sa visite
    refused = restaurant
    assert_not refused.submit(new_photos: [ upload ])
    assert_equal [ FULL ], refused.errors.full_messages
    assert_equal MAX, @alice.pending_submissions_count

    @alice.visits.pending_moderation.first.reject!
    assert_not refused.submit(new_photos: [ upload ]), "deux places, il n'en reste qu'une"
    assert Visit.new(user: @alice, restaurant: restaurants(:nouveau), **rated).submit(new_photos: [ upload ])
    2.times { @alice.visits.pending_moderation.first.reject! }
    assert refused.submit(new_photos: [ upload ])
    assert_not restaurant.submit(new_photos: [ upload ])
    assert restaurant(users(:bob)).submit(new_photos: [ upload ])
  end

  test "une nouvelle visite est refusée au-delà, sans traiter ses photos" do
    require_vips
    fill_queue(MAX - 1)
    visit = Visit.new(user: @alice, restaurant: restaurants(:nouveau), **rated)
    with_method(Visit::PhotoBatch, :store, ->(*) { flunk "photos traitées" }) do
      assert_not visit.submit(new_photos: [ upload ])
    end
    assert_equal [ FULL ], visit.errors.full_messages

    @alice.visits.pending_moderation.first.destroy!
    assert visit.submit(new_photos: [ upload ])
  end

  test "modifier une visite validée ou refusée prend une place, celle déjà en attente n'en prend pas" do
    fill_queue(MAX - 1)
    pending = @alice.visits.pending_moderation.first
    add_photo_record(pending)
    assert pending.revise({ comment: "Toujours en attente" })

    [ :approve!, :reject! ].each do |decision|
      @approved.public_send(decision)
      assert_no_changes -> { @approved.reload.attributes } do
        assert_not @approved.revise({ comment: "Encore" })
        assert_equal [ FULL ], @approved.errors.full_messages
      end
    end
    assert @approved.revise({ comment: @approved.reload.comment }) # rien ne change

    pending.approve!
    assert @approved.revise({ comment: "Encore" })
    assert_equal :pending, @approved.reload.status
  end

  test "un compte déjà au-dessus du plafond garde ses contenus" do
    fill_queue(MAX + 3)
    assert_not restaurant.submit(new_photos: [ upload("octets") ])
    assert_equal MAX + 4, @alice.reload.pending_submissions_count
  end

  test "une place prise pendant le traitement des photos compte" do
    require_vips
    fill_queue(MAX - 2)
    visit = Visit.new(user: @alice, restaurant: restaurants(:nouveau), **rated)
    original = Visit::PhotoBatch.instance_method(:store)
    meanwhile = -> { fill_queue(1) }
    with_method(Visit::PhotoBatch, :store, ->(*) { meanwhile.call; original.bind_call(self) }) do
      ActiveRecord::Base.cache { assert_not visit.submit(new_photos: [ upload ]) }
    end
    assert_equal [ FULL ], visit.errors.full_messages
  end

  test "une visite refusée se renvoie trois fois, une validation remet à zéro" do
    Visit::MAX_RESUBMISSIONS.times do |n|
      @approved.reject!
      assert @approved.revise({ comment: "Renvoi #{n}" })
      assert @approved.revise({ comment: "Renvoi #{n}, corrigé" }) # déjà en attente
      assert_equal n + 1, @approved.reload.resubmissions
    end

    @approved.reject!
    { fr: "Cette visite a déjà été renvoyée 3 fois après un refus : tu ne peux plus la modifier, seulement la supprimer.",
      en: "This visit has already been sent back 3 times after being rejected: you can no longer edit it, only delete it." }.each do |locale, message|
      I18n.with_locale(locale) do
        assert_not @approved.reload.revise({ comment: "Encore" })
        assert_equal [ message ], @approved.errors.full_messages
      end
    end
    assert @approved.reload.rejected?

    @approved.approve!
    assert_equal 0, @approved.reload.resubmissions
    @approved.reject!
    assert @approved.revise({ comment: "Encore" })
  end

  private

  # Une visite et son restaurant nouveau : deux places.
  def restaurant(user = @alice)
    visit_with_new_restaurant(User.find(user.id))
  end

  def fill_queue(count)
    # Une visite par jour et par restaurant : chacune un jour plus tôt.
    @days ||= 1
    count.times { Visit.create!(user: User.find(@alice.id), restaurant: restaurants(:nouveau), created_at: (@days += 1).days.ago, **rated) }
  end
end
