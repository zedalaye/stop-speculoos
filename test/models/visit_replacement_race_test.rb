require "test_helper"

# De vraies validations simultanées, chacune avec sa connexion : sans transaction autour du test.
class VisitReplacementRaceTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "des visites validées ensemble : la plus récente compte, sans interblocage" do
    visits = 3.times.map { |n| Visit.create!(user: users(:alice), restaurant: restaurants(:nouveau), **rated, created_at: (3 - n).days.ago) }

    10.times do
      Visit.where(id: visits).update_all(moderated: false, replaced: false)
      ready = Queue.new
      threads = visits.shuffle.map do |visit|
        Thread.new do
          ready.pop
          ActiveRecord::Base.connection_pool.with_connection do
            Visit.find(visit.id).then { |record| record.with_lock { sleep 0.02; record.approve! } }
          end
        end
      end
      visits.size.times { ready << true }
      threads.each(&:join)
      assert_equal [ [ true, true ], [ true, true ], [ true, false ] ], Visit.where(id: visits).order(:created_at).pluck(:moderated, :replaced)
    end
  end
end
