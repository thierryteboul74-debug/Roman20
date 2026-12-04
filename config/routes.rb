Rails.application.routes.draw do
  devise_for :users

  # Connecté : la racine (/) ouvre la bibliothèque
  authenticated :user do
    root to: "books#index", as: :authenticated_root
  end

  # Pas connecté : la racine (/) ouvre la page de connexion
  devise_scope :user do
    root to: "devise/sessions#new"
  end

  # Vérification de l'état de l'application
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/*
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  resources :books, only: [:index, :show, :new, :create, :destroy] do

    # Catalogue : tous les livres disponibles sur Roman 2.0
    collection do
      get :catalogue
      get :analyses_progress # analyses de PDF en cours, suivies dans la navbar
    end

    # Analyse d'un PDF importé : progression puis résultat (version lecteur)
    member do
      get :analysis
      get :analysis_progress
    end

    # Roman 2.0 : contrôle de l'import d'un PDF
    # Analyse gratuite, lancement et suivi des étapes du pipeline
    resources :corpus_versions, only: [:index, :new, :create, :show] do
      collection do
        get :preview  # Analyse gratuite du PDF : chapitres, chunks, coût estimé
        post :launch  # Lance le traitement (appels IA payants)
        get :waiting  # Attente de la création de la version de corpus
      end

      member do
        post :resume  # Reprend un traitement inachevé
        get :progress # Panneau de suivi en direct
      end
    end

    # index     GET    /books
    # show      GET    /books/:id
    # new       GET    /books/new
    # create    POST   /books
    # destroy   DELETE /books/:id
    # catalogue GET    /books/catalogue
    # analysis  GET    /books/:id/analysis

    resources :chats, only: [:index, :show, :new, :create] do
      # index   GET  /books/:book_id/chats
      # show    GET  /books/:book_id/chats/:id
      # new     GET  /books/:book_id/chats/new
      # create  POST /books/:book_id/chats
    end
  end

  resources :chats, only: [:destroy] do
    member do
      patch :theme              # Choisir un thème de questions
      patch :toggle_suggestions # Mode libre on/off
    end

    resources :messages, only: [:create]
    # create POST /chats/:chat_id/messages

    resources :artefacts, only: [:create]
    # create POST /chats/:chat_id/artefacts
  end

  # Roman 2.0 : page SANDPIT provisoire
  # Banc de test RAG + GraphRAG
  get "sandpit", to: "sandpit#show"

  # Roman 2.0 : tableau de bord du pipeline
  # Livres de l'utilisateur et état de leur traitement
  get "pipeline", to: "pipelines#index"

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      resources :works, only: [:index, :show] do
        member do
          get :suggestions
          get :chapters
          get "chunks/:chunk_id", action: :chunk, as: :chunk
          post :ask
          get "answers/:message_id", action: :answer, as: :answer
          post :feedback
        end

        # Carte du lecteur (GET) et lot de gestes (POST)
        resource :exploration, only: %i[show create]

        resource :graph, only: :show do
          get :timeline
          get "entities/:id", action: :entity, as: :entity
        end
      end
    end
  end

  resources :artefacts, only: [:index, :show]
  # index GET /artefacts
  # show  GET /artefacts/:id

  resources :authors, only: [:index, :show]
  # index GET /authors
  # show  GET /authors/:id

  resources :genres, only: [:index, :show]
  # index GET /genres
  # show  GET /genres/:id

  resources :users_books, only: [:create, :destroy]
  # create  POST   /users_books
  # destroy DELETE /users_books/:id
end
