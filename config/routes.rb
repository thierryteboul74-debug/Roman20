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
    # Roman 2.0 : contrôle de l'import d'un PDF (analyse gratuite, lancement) et suivi des étapes du pipeline
    resources :corpus_versions, only: [:index, :new, :create, :show] do
      collection do
        get :preview   # analyse gratuite du PDF déposé : chapitres, chunks, coût estimé
        post :launch   # lance le traitement (appels IA payants)
        get :waiting   # attente de la création de la version de corpus, puis bascule vers le suivi
      end
      member do
        post :resume   # reprend un traitement inachevé
        get :progress  # panneau de suivi en direct (turbo-frame rafraîchi toutes les 5 s)
      end
    end

    # index   GET    /books
    # show    GET    /books/:id
    # new     GET    /books/new
    # create  POST   /books
    # destroy DELETE /books/:id

    # Roman 2.0 : lecture du corpus (livres qui ont un graphe actif)
    resources :chapters, only: [:index]  # synopsis, résumés des chapitres et de leurs épisodes
    resources :passages, only: [:show]   # texte intégral d'un passage (tiroir des sources)
    resources :summaries, only: [:show]  # résumé détaillé (tiroir des sources)
    resources :facts, only: [:show]      # fait du graphe et ses citations (tiroir des sources)

    # Roman 2.0 : graphe des personnages et des lieux (données JSON : api/v1/works/:id/graph)
    resource :graph, only: [:show]
    resource :exploration, only: [:show] # carte du lecteur (turbo-frame à côté du graphe)
    resources :entities, only: [:show]   # fiche d'une entité (turbo-frame à côté du graphe)

    # Roman 2.0 : chat RAG (réponses avec sources), séparé des conversations classiques (chats)
    resources :rag_chats, only: [:index, :show, :create] do
      member do
        post :ask      # question de suivi dans la même conversation
        get :pending   # attente de la réponse (turbo-frame rafraîchi)
      end
    end
    resources :rag_answers, only: [] do # :id = message de l'assistant
      member do
        get :timeline    # chronologie [T] (tiroir des sources)
        get :itinerary   # itinéraire [I] (tiroir des sources)
        patch :feedback  # avis 👍 / 👎
      end
    end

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

  # Roman 2.0 : page SANDPIT provisoire (banc de test RAG + GraphRAG), à retirer quand l'application
  # sera finalisée, avec l'API JSON qu'elle utilise. Réservées aux utilisateurs connectés.
  get "sandpit", to: "sandpit#show"
  # Roman 2.0 : tableau de bord du pipeline (livres de l'utilisateur et état de leur traitement)
  get "pipeline", to: "pipelines#index"
  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      resources :works, only: [:index, :show] do
        member do
          get :suggestions
          get :chapters
          get "chunks/:chunk_id", action: :chunk, as: :chunk
          post :ask
          get "answers/:message_id", action: :answer, as: :answer # réponse conservée rouverte (aucun appel IA)
          post :feedback # avis 👍 / 👎 sur une réponse (retrait du partage si mauvaise)
        end
        resource :exploration, only: %i[show create] # carte du lecteur (GET) et lot de gestes (POST)
        resource :graph, only: :show do
          get :timeline
          get "entities/:id", action: :entity, as: :entity
        end
      end
    end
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
