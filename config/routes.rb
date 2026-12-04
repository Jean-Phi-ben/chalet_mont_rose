Rails.application.routes.draw do
  root to: "pages#home"
  # Politique de confidentialité (exigée par Google pour publier l'écran de consentement OAuth).
  get "confidentialite", to: "pages#privacy", as: :privacy
  get "mentions-legales",       to: "pages#legal", as: :legal
  get "conditions-generales",   to: "pages#terms", as: :terms

  # Fichiers pour les robots (moteurs de recherche et IA), avec un cache court.
  get "robots.txt",  to: "seo#robots",  format: false, defaults: { format: :text }
  get "sitemap.xml", to: "seo#sitemap", format: false, defaults: { format: :xml }
  get "llms.txt",    to: "seo#llms",    format: false, defaults: { format: :text }

  # Calendrier public + devis (sélection samedi → samedi)
  # Le calendrier est désormais une section de la page d'accueil ; l'ancienne URL y redirige.
  get "calendrier",       to: redirect("/#disponibilites"), as: :calendar
  get "calendrier/quote", to: "bookings#quote",    as: :calendar_quote

  # Demande de réservation + suivi client (accès par token, sans login).
  # La page de signature et ses actions sont exposées sous /reservations/:token/contract.
  resources :reservations, only: %i[create show], param: :token do
    member do
      get  :contract
      post :request_otp,    path: "contract/otp"
      post :sign_contract,  path: "contract/sign"
      get  :signed_contract_pdf, path: "contract/pdf"
    end
  end

  # Webhooks fournisseurs (CSRF désactivé sur le contrôleur)
  post "webhooks/swikly", to: "webhooks/swikly#create"
  post "webhooks/beds24", to: "webhooks/beds24#create"

  # --- Connexion client via Google (OmniAuth) ------------------------------
  # La phase de requête (POST /auth/google_oauth2) est gérée par le middleware
  # OmniAuth ; on déclare ici la page de connexion, le callback et l'échec.
  get  "connexion",               to: "sessions/omniauth#new",     as: :login
  get  "inscription",             to: "registrations#new",         as: :signup
  post "inscription",             to: "registrations#create"
  # Vérification de l'adresse email après inscription (page d'attente, renvoi, lien reçu).
  get  "inscription/verification",  to: "email_verifications#pending", as: :verification_pending
  post "inscription/verification",  to: "email_verifications#create"
  get  "verification-email/:token", to: "email_verifications#show",    as: :email_verification
  get  "auth/:provider/callback", to: "sessions/omniauth#create"
  match "auth/failure",           to: "sessions/omniauth#failure", via: %i[get post]

  # --- Espace client (cloisonné de l'admin) --------------------------------
  scope path: "espace", module: "account", as: "account" do
    get   "/",             to: "dashboard#index", as: :root
    get   "profil",        to: "profiles#edit",   as: :profile
    patch "profil",        to: "profiles#update"
    get   "factures/:id",  to: "invoices#show",   as: :invoice
    get   "documents",     to: "documents#index", as: :documents
    get   "documents/:id", to: "documents#show",  as: :document
  end

  namespace :admin do
    root to: "dashboard#index"
    resources :weekly_rates do
      collection do
        get  :bulk_edit,   path: "bulk"
        post :bulk_update, path: "bulk"
      end
    end
    resources :bookings, only: %i[index show new create edit update destroy] do
      collection do
        get :archived
        get :quote
      end
      member do
        patch :confirm
        patch :reject
        patch :cancel
        post  :send_balance_reminder
        post  :resend_email
        patch :unlock_contract
      end
    end
    resources :invoices, only: %i[index show update] do
      collection do
        get :archived
      end
      member do
        patch :mark_received
        patch :mark_awaiting
        patch :archive
      end
    end
    resource :booking_setting, only: %i[show update]
    resource :tourist_tax_periods, only: :update
    resources :clients, only: %i[show edit update]
    resources :documents
    resources :email_logs, only: %i[index show]
    resources :notes, only: %i[create update destroy] do
      collection do
        get :archived
      end
      member do
        patch :toggle
        patch :archive
        patch :unarchive
      end
    end
  end
  resource :session
  resources :passwords, param: :token
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"
end
