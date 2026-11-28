namespace :admin do
  find_user = ->(email) do
    abort "Usage : bin/rails \"admin:grant[adresse@exemple.fr]\" (ou admin:revoke)" if email.blank?

    User.find_by(email: email) || abort("Aucun compte avec cette adresse.")
  end

  desc "Nomme admin un compte activé : bin/rails \"admin:grant[adresse@exemple.fr]\""
  task :grant, [ :email ] => :environment do |_task, args|
    user = find_user.call(args[:email])
    abort "Ce compte n'est pas activé : il ne peut pas devenir admin." unless user.activated?

    user.update!(admin: true)
    puts "#{user.username} est admin."
  end

  desc "Retire le rôle admin : bin/rails \"admin:revoke[adresse@exemple.fr]\""
  task :revoke, [ :email ] => :environment do |_task, args|
    user = find_user.call(args[:email])

    user.update!(admin: false)
    puts "#{user.username} n'est plus admin."
  end
end
