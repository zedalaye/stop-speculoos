Rails.application.routes.draw do
  # Email preview in development
  mount LetterOpenerWeb::Engine, at: "/letter_opener" if Rails.env.development?

  # Authentication routes
  get    "sign_in",  to: "sessions#new",     as: :sign_in
  post   "sign_in",  to: "sessions#create"
  delete "sign_out", to: "sessions#destroy", as: :sign_out

  get  "sign_up", to: "registrations#new",  as: :sign_up
  post "sign_up", to: "registrations#create"

  # Les jetons reçus par e-mail ne sont jamais dans le chemin ni dans la requête, donc
  # dans aucun journal : fragment de l'adresse, puis champ du formulaire.
  get   "activate", to: "activations#edit", as: :activate
  patch "activate", to: "activations#update"

  resources :password_resets, only: [ :new, :create ]
  get   "new_password", to: "password_resets#edit", as: :new_password
  patch "new_password", to: "password_resets#update"

  # Mon compte
  resource :account, only: :show do
    scope module: :accounts do
      resource :password, only: :update
      resource :other_sessions, only: :destroy
      resource :deletion, only: [ :new, :destroy ]
    end
  end
  resource :team, only: :update
  # Ancienne adresse de « Mon équipe » : redirection définitive (301).
  get "team", to: redirect("/account")

  # Main application routes
  # Un restaurant s'ajoute avec une visite : l'ancienne adresse y mène (301).
  get "restaurants/new", to: redirect("/visits/new")
  # Le restaurant d'un lieu de Google, s'il est déjà dans l'app (JSON, pour le formulaire).
  # En POST : ni l'identifiant ni la position n'apparaissent dans une adresse.
  post "restaurants/place", to: "restaurants#place", as: :restaurant_place
  # Les restaurants autour d'une position (JSON, pour le formulaire). En POST : la position
  # n'apparaît jamais dans une adresse.
  post "restaurants/nearby", to: "restaurants#nearby", as: :nearby_restaurants
  resources :restaurants, only: [ :index, :show ] do
    resources :visits, only: [ :new, :create ]
    resource :reaction, only: [ :update, :destroy ]
  end

  # Après une visite sans compte : merci, et l'invitation à s'inscrire.
  get "visits/merci", to: "visits#thanks", as: :visit_thanks

  # Sans restaurant dans l'adresse : on le cherche, ou on l'ajoute avec la visite.
  resources :visits, only: [ :show, :index, :new, :create, :edit, :update, :destroy ] do
    resource :reaction, only: [ :update, :destroy ]
  end

  # Photos : uniquement des variantes, selon Visit.visible_to
  get "visits/:visit_id/photos/:id/:variant", to: "visit_photos#show", as: :visit_photo, constraints: { variant: /thumb|medium/ }
  post "visits/:visit_id/photos/:id/report", to: "photo_reports#create", as: :visit_photo_report

  # Modération des visites et des restaurants, réservée aux admins
  namespace :admin do
    resources :visits, :restaurants, only: :index do
      member do
        patch :approve
        patch :reject
        patch :restore
      end
    end
    # Déplacer une visite vers un autre restaurant, ou fusionner un restaurant en double avec un
    # autre : d'abord le choix du restaurant, puis l'action.
    resources :visits, only: [] do
      member do
        get :move, action: :move_targets
        patch :move
      end
    end
    resources :restaurants, only: [] do
      member do
        get :merge, action: :merge_targets
        patch :merge
      end
    end
    # Visites et restaurants refusés, qu'un admin peut remettre en attente.
    get "rejected", to: "rejected#index", as: :rejected

    resources :photos, only: [ :index, :destroy ] do
      patch :keep, on: :member
    end
  end

  # Pages publiques des équipes (partage) : « Rejoindre l'équipe » mène à l'inscription.
  get "equipes/:team", to: "team_pages#show", as: :team_page, constraints: { team: /stop|love/ }

  # Static pages
  get "regles", to: "pages#rules", as: :rules
  get "mentions-legales", to: "pages#legal_notice", as: :legal_notice
  get "donnees-personnelles", to: "pages#privacy", as: :privacy
  # Ancienne adresse de la page : redirection définitive (301).
  get "manifesto", to: redirect("/regles")

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  root "home#index"
end
