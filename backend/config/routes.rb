Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    post "login", to: "auth#login"
    delete "logout", to: "auth#logout"
    get "me", to: "auth#me"

    resource :account, only: %i[show update] do
      post :regenerate_overlay_token
      put :logo
      delete :logo, action: :remove_logo
    end
    # Every account on the platform (platform admins)
    namespace :admin do
      resources :accounts, only: %i[index create update destroy] do
        post :enter, on: :member
      end
    end

    # The club's YouTube lives, and the tables each one shows
    resources :live_streams, only: %i[index create update destroy] do
      post :refresh, on: :member
    end
    resources :sponsors, only: %i[index create update destroy] do
      put :order, on: :collection
    end
    resources :users, only: %i[index create update destroy]
    resources :game_types, only: %i[index create update destroy]
    resources :pool_tables, only: %i[index show create update destroy] do
      member do
        post :regenerate_token
        post :regenerate_referee_token
        post :clear
        post :shot_clock
      end
    end
    resources :players, only: %i[index show create update destroy]
    resources :teams, only: %i[index show create update destroy] do
      put :roster, on: :member
    end
    resources :tournaments, only: %i[index show create update destroy] do
      member do
        post :start
        post :reset
        post :end_early
        post :archive
        post :unarchive
        post :draw
        post :swap_draw
        post :clear_draw
      end
      resources :entries, only: %i[create update destroy]
    end
    resources :fixtures, only: :show do
      member do
        post :walkover
        post :add_rubber
        post :substitute
        post :swap
      end
    end
    resources :matches, only: %i[index show create update destroy] do
      member do
        put :lineup
        put :result
        delete :result, action: :clear_result
        post :assign
        post :start
        post :score
        post :undo
        post :unstart
        post :finish
        # Plays cut from the live of the match's table
        post :clip
        delete "clips/:clip_id", action: :destroy_clip
      end
    end

    # Ball tracking (tracker/): shots seen on the tables, their trajectories
    resources :match_shots, only: %i[index show] do
      post :analyse, on: :member
    end
    scope :tracker, controller: :tracker, as: :tracker do
      get :snapshot
      post :corners
      post :scan
      post :watching
    end
    # Called by the tracker service only (TRACKER_TOKEN)
    namespace :internal do
      scope :tracker, controller: :tracker, as: :tracker do
        get :watch
        post :shots
        post :scan_progress
      end
    end

    # Import from the Federação Portuguesa de Bilhar (portalbilhar.pt)
    scope :fpb, controller: :fpb, as: :fpb do
      get :variants
      get :competitions
      get :teams
      get :athletes
      post :import
      post :sync
    end

    # Public snapshots for OBS overlays (the token is the only key)
    get "overlay/tables/:token", to: "overlays#table"
    get "overlay/all/:token", to: "overlays#all"

    # Public pages of a match or a tournament, followed live (QR code)
    get "public/matches/:token", to: "public#match"
    get "public/tournaments/:token", to: "public#tournament"

    # Public referee page of a table (QR code on the scoring screen): scores the
    # games of that table with no sign-in; the token is the only key
    scope "referee/:token", controller: :referee, as: :referee do
      get "/", action: :show
      post :shot_clock
      scope "matches/:id" do
        post :start
        post :score
        post :undo
        post :unstart
        post :finish
      end
    end
  end
end
