require "test_helper"

# Les jetons reçus par e-mail ne doivent apparaître dans aucun journal.
class TokenLogsTest < ActionDispatch::IntegrationTest
  test "ni chemin, ni requête, ni paramètre, ni redirection dans les logs" do
    tokens = [ users(:carole).generate_token_for(:activation), users(:alice).generate_token_for(:password_reset) ]

    logs = capture_logs do
      [ activate_path, new_password_path ].zip(tokens).each do |path, token|
        get path
        # Refus, erreur de saisie, erreur de paramètres, puis succès.
        patch path, params: { token: "#{token}x", user: { password: "x" } }
        patch path, params: { token: token, user: { password: "court" } }
        patch path, params: { token: token }
        patch path, params: { token: token, user: { username: "carole", password: "tout-nouveau", password_confirmation: "tout-nouveau", team: "stop" } }
        delete sign_out_path
      end
    end

    assert users(:carole).reload.activated?
    assert users(:alice).reload.authenticate("tout-nouveau")
    assert_match "Started PATCH", logs
    tokens.each { |token| assert_not_includes logs, token.first(40) }
  end

  test "aucune route n'a de jeton dans son chemin" do
    assert_empty Rails.application.routes.routes.map { |route| route.path.spec.to_s }.grep(/token/)
  end

  test "les liens des e-mails ont leur jeton dans le fragment, jamais envoyé au serveur" do
    [ UserMailer.activation(users(:carole)), UserMailer.password_reset(users(:alice)) ].each do |mail|
      [ mail.text_part, mail.html_part ].each do |part|
        uri = URI(part.body.to_s[%r{http://example\.com/\w+#[^\s"<]+}])
        assert_nil uri.query
        assert_operator uri.fragment.length, :>, 40
        assert_includes %w[/activate /new_password], uri.path
      end
    end
  end

  private

  def capture_logs
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io, level: :debug)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end
end
