require "test_helper"

class UserMailerTest < ActionMailer::TestCase
  test "e-mail d'activation" do
    carole = users(:carole)
    mail = UserMailer.activation(carole)

    assert_equal [ carole.email ], mail.to
    assert_equal I18n.t("user_mailer.activation.subject", app: I18n.t("app.name")), mail.subject
    token = mail.text_part.body.to_s[%r{/activate#([^\s"]+)}, 1]
    assert_equal carole, User.find_by_token_for(:activation, token)
    assert_match "http://example.com/activate#", mail.html_part.body.to_s
  end

  test "e-mail à un compte déjà activé : aucun jeton" do
    alice = users(:alice)
    mail = UserMailer.already_registered(alice)

    assert_equal [ alice.email ], mail.to
    assert_equal I18n.t("user_mailer.already_registered.subject", app: I18n.t("app.name")), mail.subject
    assert_match "http://example.com/password_resets/new", mail.text_part.body.to_s
    assert_match "http://example.com/password_resets/new", mail.html_part.body.to_s
    assert_no_match %r{/activate|/new_password}, mail.to_s
  end

  test "e-mail de réinitialisation du mot de passe" do
    alice = users(:alice)
    mail = UserMailer.password_reset(alice)

    assert_equal [ alice.email ], mail.to
    assert_equal I18n.t("user_mailer.password_reset.subject", app: I18n.t("app.name")), mail.subject
    token = mail.text_part.body.to_s[%r{/new_password#([^\s"]+)}, 1]
    assert_equal alice, User.find_by_token_for(:password_reset, token)
  end

  test "objets : le nom en tête, tel quel, dans les deux langues" do
    {
      activation: [ "Active ton compte", "Activate your account" ],
      already_registered: [ "Tu as déjà un compte", "You already have an account" ],
      password_reset: [ "Réinitialise ton mot de passe", "Reset your password" ]
    }.each do |action, subjects|
      %i[fr en].zip(subjects).each do |locale, text|
        mail = I18n.with_locale(locale) { UserMailer.public_send(action, users(:alice)).message }
        assert_equal "Un p’tit café\u00a0? #{text}", mail.subject
        # Après encodage de l'en-tête, comme à la réception.
        assert_equal mail.subject, Mail.new(mail.to_s).subject
      end
    end
  end

  test "corps : le nom en titre et en signature, sans entité en trop" do
    %i[activation already_registered password_reset].each do |action|
      %i[fr en].each do |locale|
        mail = I18n.with_locale(locale) { UserMailer.public_send(action, users(:alice)).message }
        html = Nokogiri::HTML(mail.html_part.decoded)
        assert_equal "Un p’tit café\u00a0?", html.at("h1").text
        assert_no_match(/&amp;(#|nbsp|rsquo)/, mail.html_part.decoded)
        text = mail.text_part.decoded
        assert_match "Un p’tit café\u00a0? - http://example.com/", text
        assert_no_match(/&#?\w+;|translation[ _]missing/i, text)
      end
    end
  end

  test "dans une phrase, le nom est entre guillemets" do
    { fr: "sur «\u00a0Un p’tit café\u00a0?\u00a0». Pour", en: "to “Un p’tit café\u00a0?”. To" }.each do |locale, sentence|
      mail = I18n.with_locale(locale) { UserMailer.activation(users(:carole)).message }
      assert_includes mail.text_part.decoded, sentence
    end
  end
end
