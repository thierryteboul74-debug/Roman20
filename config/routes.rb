Rails.application.routes.draw do
  devise_for :users
  # root to: "pages#home"

  # Connecté : la racine (/) ouvre la bibliothèque
  authenticated :user do
    root to: "books#index", as: :authenticated_root
  end

  # Pas connecté : la racine (/) ouvre la page de connexion
  devise_scope :user do
    root to: "devise/sessions#new"
  end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"

  resources :books, only: [:index, :show, :new, :create, :destroy] do
    # index   GET    /books
    # show    GET    /books/:id
    # new     GET    /books/new
    # create  POST   /books
    # destroy DELETE /books/:id

    resources :chats, only: [:index, :show, :new, :create] do
      # index   GET    /books/:book_id/chats
      # show    GET    /user/user_id/books/:book_id/chats/:id
      # create  POST   /books/:book_id/chats
      # destroy DELETE /books/:book_id/chats/:id
    end
  end

  resources :chats, only: [:destroy] do
    member do
      patch :theme               # PATCH /chats/:id/theme : choisir un thème de questions
      patch :toggle_suggestions  # PATCH /chats/:id/toggle_suggestions : mode libre on/off
    end
    resources :messages, only: [:create]
    # create  POST   /chats/:chat_id/messages
    resources :artefacts, only: [:create]
    # create  POST   /chats/:chat_id/artefacts
  end

  resources :artefacts, only: [:index, :show]
  # index   GET    /artefacts
  # show    GET    /artefacts/:id

  resources :authors, only: [:index, :show]
  # index   GET    /authors
  # show    GET    /authors/:id

  resources :genres, only: [:index, :show]
  # index   GET    /genres
  # show    GET    /genres/:id

  resources :users_books, only: [:create, :destroy]
  # create  POST   /users_books
  # destroy DELETE /users_books/:id
end
