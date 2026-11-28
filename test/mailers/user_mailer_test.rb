require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  test "e-mail d'activation" do
    carole = users(:carole)
    mail = UserMailer.activation(carole)

    assert_equal [ carole.email ], mail.to
    assert_equal I18n.t("user_mailer.activation.subject"), mail.subject
    token = mail.text_part.body.to_s[%r{/activate/([^\s"]+)}, 1]
    assert_equal carole, User.find_by_token_for(:activation, token)
    assert_match "http://example.com/activate/", mail.html_part.body.to_s
  end

  test "e-mail à un compte déjà activé : aucun jeton" do
    alice = users(:alice)
    mail = UserMailer.already_registered(alice)

    assert_equal [ alice.email ], mail.to
    assert_equal I18n.t("user_mailer.already_registered.subject"), mail.subject
    assert_match "http://example.com/password_resets/new", mail.text_part.body.to_s
    assert_match "http://example.com/password_resets/new", mail.html_part.body.to_s
    assert_no_match %r{/activate/|/edit}, mail.to_s
  end

  test "e-mail de réinitialisation du mot de passe" do
    alice = users(:alice)
    mail = UserMailer.password_reset(alice)

    assert_equal [ alice.email ], mail.to
    assert_equal I18n.t("user_mailer.password_reset.subject"), mail.subject
    token = mail.text_part.body.to_s[%r{/password_resets/([^/\s"]+)/edit}, 1]
    assert_equal alice, User.find_by_token_for(:password_reset, token)
  end
end
