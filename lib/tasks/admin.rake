namespace :admin do
  find_user = ->(email) do
    abort "Usage : bin/rails \"admin:grant[adresse@exemple.fr]\" (ou admin:revoke)" if email.blank?

    User.find_by(email: email) || abort("Aucun compte avec cette adresse.")
  end

  # L'adresse n'est affichée nulle part : on peut aussi donner le pseudo.
  find_member = ->(login, task) do
    abort "Usage : bin/rails \"#{task.name}[adresse@exemple.fr]\" (ou le pseudo)" if login.blank?

    User.find_by(email: login) || User.find_by(username: login) || abort("Aucun compte avec cette adresse ou ce pseudo.")
  end

  desc "Nomme admin un compte activé : bin/rails \"admin:grant[adresse@exemple.fr]\""
  task :grant, [ :email ] => :environment do |_task, args|
    user = find_user.call(args[:email])
    abort "Ce compte n'est pas activé : il ne peut pas devenir admin." unless user.activated?

    abort "Ce compte est suspendu : il ne peut pas devenir admin." if user.suspended?

    user.update!(admin: true)
    puts "#{user.username} est admin."
  end

  desc "Retire le rôle admin : bin/rails \"admin:revoke[adresse@exemple.fr]\""
  task :revoke, [ :email ] => :environment do |_task, args|
    user = find_user.call(args[:email])

    user.update!(admin: false)
    puts "#{user.username} n'est plus admin."
  end

  desc "Suspend un compte et ferme ses connexions : bin/rails \"admin:suspend[adresse@exemple.fr]\" (ou le pseudo)"
  task :suspend, [ :login ] => :environment do |task, args|
    user = find_member.call(args[:login], task)

    abort "Ce compte est déjà suspendu." unless user.suspend!
    puts "Compte suspendu#{" : #{user.username}" if user.username}. Son contenu reste en place."
  rescue User::LastAdminError
    abort "C'est le dernier admin : nommes-en un autre avant de suspendre ce compte."
  end

  desc "Rétablit un compte suspendu : bin/rails \"admin:unsuspend[adresse@exemple.fr]\" (ou le pseudo)"
  task :unsuspend, [ :login ] => :environment do |task, args|
    user = find_member.call(args[:login], task)

    abort "Ce compte n'est pas suspendu." unless user.unsuspend!
    puts "Compte rétabli#{" : #{user.username}" if user.username}."
  end

  desc "Remplace le pseudo d'un compte par un pseudo neutre : bin/rails \"admin:reset_username[adresse@exemple.fr]\" (ou le pseudo)"
  task :reset_username, [ :login ] => :environment do |task, args|
    user = find_member.call(args[:login], task)
    abort "Ce compte n'a pas encore de pseudo." if user.username.blank?

    user.reset_username!
    puts "Nouveau pseudo : #{user.username}."
  end
end
