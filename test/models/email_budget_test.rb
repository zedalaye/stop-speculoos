require "test_helper"

class EmailBudgetTest < ActiveSupport::TestCase
  include RateLimitHelper

  test "une heure puis un jour, chacun sa limite" do
    with_rate_limit_store do
      with_env("SIGN_UP_EMAILS_PER_HOUR" => "2", "SIGN_UP_EMAILS_PER_DAY" => "3") do
        freeze_time do
          assert_equal [ true, true, false, false ], Array.new(4) { EmailBudget.sign_up.spend }
          travel 61.minutes
          assert_equal [ true, false ], Array.new(2) { EmailBudget.sign_up.spend }, "les refus de l'heure ne comptent pas dans le jour"
          travel 23.hours
          assert EmailBudget.sign_up.spend
        end
      end
    end
  end

  test "inscription : la part d'un réseau et d'un site suit le plafond du jour" do
    with_rate_limit_store do
      with_env("SIGN_UP_EMAILS_PER_HOUR" => "100", "SIGN_UP_EMAILS_PER_DAY" => "10") do
        from = ->(network, site) { EmailBudget.spend_sign_up(network: network, site: site) }
        assert_equal [ true ] * 4 + [ false ] * 10, Array.new(14) { from.("a", "s") }
        assert_equal [ true, false ], Array.new(2) { from.("b", "s") }
        assert_equal [ true ] * 4, Array.new(4) { from.("c", "t") }, "les refus ne comptent pas dans le plafond du site"
        assert_equal [ true, false ], [ from.("d", "u"), from.("e", "v") ]
      end
    end
  end

  test "chacun sa part" do
    with_rate_limit_store do
      with_env("SIGN_UP_EMAILS_PER_HOUR" => "1", "PASSWORD_RESET_EMAILS_PER_HOUR" => "1", "PASSWORD_RESET_EMAILS_PER_DAY" => "1") do
        assert_equal [ true, false ], Array.new(2) { EmailBudget.sign_up.spend }
        assert_equal [ true, false ], Array.new(2) { EmailBudget.password_reset.spend }
      end
    end
  end

  test "une alerte par période, sans adresse" do
    logs = capture_logs do
      with_rate_limit_store do
        with_env("PASSWORD_RESET_EMAILS_PER_HOUR" => "1") { 4.times { EmailBudget.password_reset.spend } }
      end
    end
    assert_equal [ "[e-mails] ALERTE plafond atteint (mot de passe oublié, 1 hour) : plus d'envoi jusqu'à la fin de la période." ],
      logs.lines.grep(/ALERTE/).map(&:strip)
  end

  test "une variable vide ou absurde laisse la valeur par défaut" do
    [ nil, "", " ", "0", "-3", "beaucoup", "1e3" ].each do |value|
      with_env("SIGN_UP_EMAILS_PER_HOUR" => value) do
        with_rate_limit_store { assert_equal [ true, true ], Array.new(2) { EmailBudget.sign_up.spend }, value.inspect }
        with_rate_limit_store(step: 1000) { assert_not EmailBudget.sign_up.spend, value.inspect }
      end
    end
  end

  test "sans cache, rien n'est bloqué" do
    assert Array.new(200) { EmailBudget.sign_up.spend }.all?
  end

  private

  def capture_logs
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end
end
