require "test_helper"

class UserTest < ActiveSupport::TestCase
  def valid_user(**attributes)
    User.new({ email: "dora@example.com", username: "dora" }.merge(attributes))
  end

  test "une inscription sans mot de passe est valide" do
    assert valid_user.valid?
  end

  test "l'e-mail est obligatoire, bien formé et unique sans tenir compte de la casse" do
    assert_not valid_user(email: "").valid?
    assert_not valid_user(email: "pas-un-email").valid?

    user = valid_user(email: "ALICE@example.com")
    assert_not user.valid?
    assert user.errors.added?(:email, :taken, value: "alice@example.com")
  end

  test "le pseudo est obligatoire une fois le compte activé, fait 3 à 20 caractères et est unique" do
    assert valid_user(username: nil).valid?
    assert_not valid_user(username: nil, activated_at: Time.current).valid?
    assert_not valid_user(username: "", activated_at: Time.current).valid?
    assert_not valid_user(username: "ab").valid?
    assert_not valid_user(username: "a" * 21).valid?
    assert valid_user(username: "a" * 20).valid?
    assert_not valid_user(username: "Alice").valid?
  end

  test "l'e-mail et le pseudo sont normalisés" do
    user = valid_user(email: "  Dora@Example.COM ", username: " Dora ")
    assert_equal "dora@example.com", user.email
    assert_equal "dora", user.username
  end

  test "le mot de passe, s'il est fourni, fait au moins 8 caractères" do
    assert_not valid_user(password: "court").valid?
    assert valid_user(password: "assez-long").valid?
  end

  test "la confirmation du mot de passe doit correspondre" do
    assert_not valid_user(password: "assez-long", password_confirmation: "autre-chose").valid?
    assert valid_user(password: "assez-long", password_confirmation: "assez-long").valid?
  end

  test "le mot de passe est obligatoire quand on le définit" do
    assert_not valid_user.valid?(:password_change)
    assert valid_user(password: "assez-long").valid?(:password_change)
  end

  test "activated? et les scopes d'activation" do
    assert users(:alice).activated?
    assert_not users(:carole).activated?
    assert_includes User.activated, users(:alice)
    assert_includes User.pending_activation, users(:carole)
    assert_not_includes User.activated, users(:carole)
  end

  test "le jeton d'activation retrouve l'utilisateur, puis ne sert plus après activation" do
    carole = users(:carole)
    token = carole.generate_token_for(:activation)
    assert_equal carole, User.find_by_token_for(:activation, token)

    carole.update!(username: "carole", activated_at: Time.current)
    assert_nil User.find_by_token_for(:activation, token)
  end

  test "le jeton d'activation expire après 24 heures" do
    token = users(:carole).generate_token_for(:activation)
    travel 25.hours do
      assert_nil User.find_by_token_for(:activation, token)
    end
  end

  test "le jeton de réinitialisation expire après 15 minutes" do
    token = users(:alice).generate_token_for(:password_reset)
    assert_equal users(:alice), User.find_by_token_for(:password_reset, token)
    travel 16.minutes do
      assert_nil User.find_by_token_for(:password_reset, token)
    end
  end

  test "le jeton de réinitialisation ne sert plus après un changement de mot de passe" do
    alice = users(:alice)
    token = alice.generate_token_for(:password_reset)
    alice.update!(password: "tout-nouveau")
    assert_nil User.find_by_token_for(:password_reset, token)
  end

  test "le mot de passe fait au plus 72 octets" do
    assert valid_user(password: "a" * 72).valid?
    [ "a" * 73, "é" * 37 ].each do |password|
      user = valid_user(password: password)
      assert_not user.valid?
      assert_equal [ "Mot de passe est trop long (maximum 72 octets, soit 72 caractères sans accent)" ], user.errors.full_messages
    end
  end

  test "un mot de passe ne passe pas avec des caractères en trop" do
    user = valid_user(password: "a" * 72, activated_at: Time.current)
    user.save!
    assert_equal user, User.authenticate_activated(email: user.email, password: "a" * 72)
    assert_nil User.authenticate_activated(email: user.email, password: "a" * 73)
  end

  test "pseudos acceptés, accents français compris" do
    [ "andré", "Léa-Marie", "noël", "françois", "cœur", "d'artagnan", "jean paul", "max_2000", "ünal", "strauß", "łukasz", "île" ].each do |username|
      user = valid_user(username: username)
      assert user.valid?, "#{username} : #{user.errors.full_messages.to_sentence}"
    end
  end

  test "pseudos refusés : autres alphabets, caractères invisibles, signes" do
    [ "аlice2", "bоb", "ΑΒΓ", "日本語", "bo\u200Bbby", "bo\u202Ebby", "a\u0336bc", "bob\u00ADby", "ılker", "bobby!", "<b>bob</b>", "bob@x", "bob  ..", "j.r.r", "k.fe", "cafe.com", "-bob", "bob.", "bo\nbby", "😀😀😀" ].each do |username|
      user = valid_user(username: username)
      assert_not user.valid?, username.inspect
      assert user.errors.of_kind?(:username, :unacceptable), username.inspect
    end
  end

  test "les variantes Unicode d'un pseudo sont le même pseudo" do
    assert_equal "andré", valid_user(username: "Andre\u0301").username
    assert_equal "alice", valid_user(username: "ＡＬＩＣＥ").username
    assert_equal "d'artagnan", valid_user(username: "D’Artagnan").username
    assert valid_user(username: "ＡＬＩＣＥ").tap(&:valid?).errors.of_kind?(:username, :taken)
  end

  test "pseudos trop ressemblants à un pseudo existant" do
    valid_user(email: "noel@example.com", username: "Noël 10").save!
    %w[a1ice alicé a-l-i-c-e ali_ce b0b noel1o noël-lo noelio].each do |username|
      user = valid_user(username: username)
      assert_not user.valid?, username
      assert_equal [ "Pseudo ressemble trop à un pseudo existant" ], user.errors.full_messages
    end
    %w[alicia bobby noël malice].each { |username| assert valid_user(username: username).valid?, username }
  end

  test "un compte garde son pseudo, et un ancien pseudo ne bloque pas le compte" do
    alice = users(:alice)
    assert alice.update(username: "Alicé")
    assert_equal Username.skeleton("alice"), alice.username_skeleton

    [ "old!name", "j.r.r", "admin" ].each do |username|
      alice.update_columns(username: username, username_skeleton: nil)
      assert alice.reload.update(password: "tout-nouveau-#{username}"), username
      assert_equal username, alice.reload.username
    end
  end

  test "i, l et 1, rn et m, vv et w se confondent, dans les deux sens" do
    [ %w[pierre p1erre plerre], %w[marne mame], %w[william vvilliam wi11iam], %w[vwa vvva wva], %w[rnarie marie] ].each do |usernames|
      usernames.permutation(2) do |existing, lookalike|
        other = valid_user(email: "autre@example.com", username: existing).tap(&:save!)
        user = valid_user(username: lookalike)
        assert_not user.valid?, "#{lookalike} avec #{existing}"
        assert user.errors.of_kind?(:username, :too_similar)
        other.destroy!
      end
    end
  end

  test "pseudos réservés, et ce qui leur ressemble" do
    %w[admin Admin ADM1N adrnin àdmin ad_min moderation modération rnoderation modo équipe equipe equ1pe lequipe
       support aide contact k-fe kfe un-ptit-café stop-speculoos].each do |username|
      { fr: "Pseudo n'est pas disponible", en: "Username is not available" }.each do |locale, message|
        I18n.with_locale(locale) do
          user = valid_user(username: username)
          assert_not user.valid?, username
          assert_equal [ message ], user.errors.full_messages, username
        end
      end
    end
    %w[administre badminton teamo supporter caféine speculoos membre2 kofi].each { |username| assert valid_user(username: username).valid?, username }
    assert_empty Username::RESERVED.reject { |name| Username.reserved?(name) }
  end

  test "la base refuse aussi deux pseudos de même squelette" do
    assert_raises(ActiveRecord::RecordNotUnique) do
      valid_user(username: "a1ice").save!(validate: false)
    end
  end

  test "changer de mot de passe ferme les connexions du compte, et d'elles seules" do
    tokens = [ users(:alice), users(:alice), users(:bob) ].map { |user| UserSession.start(user) }
    users(:alice).update!(username: "alice2")
    assert tokens.all? { |token| UserSession.resume(token) }

    users(:alice).update!(password: "tout-nouveau")
    assert_equal [ nil, nil, users(:bob) ], tokens.map { |token| UserSession.resume(token)&.user }
  end

  test "suspendre puis rétablir un compte, même ancien et invalide" do
    alice = users(:alice)
    alice.update_columns(username: "x")
    freeze_time do
      assert alice.suspend!
      assert_equal Time.current, alice.reload.suspended_at
      travel 1.minute
      assert_not alice.suspend!
      assert_equal 1.minute.ago, alice.reload.suspended_at
    end
    assert_not_includes User.active, alice
    assert alice.unsuspend!
    assert_not alice.unsuspend!
    assert_includes User.active, alice.reload
  end

  test "le dernier admin ne peut pas être suspendu : un admin suspendu ou non activé ne compte pas" do
    users(:alice).update!(admin: true)
    users(:carole).update!(admin: true)
    assert users(:alice).suspend!
    assert_raises(User::LastAdminError) { users(:diane).suspend! }
    assert_not users(:diane).reload.suspended?
    assert users(:carole).suspend!

    users(:alice).unsuspend!
    assert users(:diane).suspend!
  end

  test "un pseudo neutre remplace l'ancien, sans passer par les validations" do
    alice = users(:alice)
    alice.update_columns(username: "x", username_skeleton: nil)
    alice.reset_username!
    assert_match(/\Amembre-[2-9]{6}\z/, alice.reload.username)
    assert_equal Username.skeleton(alice.username), alice.username_skeleton
    assert alice.valid?

    previous = alice.username
    alice.reset_username!
    assert_not_equal previous, alice.username
  end

  test "un compte n'est pas admin par défaut" do
    user = valid_user
    user.save!
    assert_not user.reload.admin?
  end

  test "restaurants visités" do
    assert_includes users(:alice).visited_restaurants, restaurants(:brasserie)
  end
end
