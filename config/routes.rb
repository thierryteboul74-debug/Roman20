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

  resources :books, only: [:index, :show, :new, :create, :edit, :update, :destroy] do

    # Catalogue : tous les livres disponibles sur Roman 2.0
    collection do
      get :catalogue
      get :analyses_progress # analyses de PDF en cours, suivies dans la navbar
    end

    # Analyse d'un PDF importé : progression puis résultat (version lecteur)
    member do
      get :analysis
      get :analysis_progress
      get :confirm_destroy # avertissements avant la suppression définitive (admin)
      delete :discard_import # abandonner un import qui n'a pas abouti (importateur ou admin)
      get :universe       # Mon univers : accueil du livre (reprendre, Chat, Explorer, What If)
      patch :cover         # Remplacer / charger la couverture du livre (Cloudinary)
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

    # Demande de suppression du livre par un lecteur ; un administrateur la traite ensuite
    resources :deletion_requests, only: [:create] # POST /books/:book_id/deletion_requests

    # index     GET    /books
    # show      GET    /books/:id
    # new       GET    /books/new
    # create    POST   /books
    # destroy   DELETE /books/:id
    # catalogue GET    /books/catalogue
    # analysis  GET    /books/:id/analysis

    # Roman 2.0 : lecture du corpus (livres qui ont un graphe actif), réservée aux administrateurs
    resources :chapters, only: [:index]  # synopsis, résumés des chapitres et de leurs épisodes
    resources :passages, only: [:show]   # texte intégral d'un passage (tiroir des sources)
    resources :summaries, only: [:show]  # résumé détaillé (tiroir des sources)
    resources :facts, only: [:show]      # fait du graphe et ses citations (tiroir des sources)
    # Narrative Backbone : inspection interne du registre des événements (administrateurs, jamais montrée aux lecteurs)
    resource :backbone, only: %i[show create]

    # What If : arc narratif cliquable, divergence, conséquences, hypothèses (WhatIfsController)
    resource :what_if, only: [:show] do
      get "events/:key", action: :event, as: :event
      post :scenarios, action: :create, as: :scenarios
      get "scenarios/:id", action: :scenario, as: :scenario
      post "scenarios/:id/choose", action: :choose, as: :choose
    end

    # Roman 2.0 : graphe des personnages et des lieux (données JSON : api/v1/works/:id/graph)
    resource :graph, only: [:show]
    resource :exploration, only: [:show, :destroy] do # carte du lecteur (sous-menu « Explorer » de la barre latérale)
    end
    resources :entities, only: [:show]   # fiche d'une entité (turbo-frame à côté du graphe)
    resource :story, only: [:show]       # « Le récit » : synopsis ou résumés des chapitres choisis (zone d'information)

    # Ma bibliothèque : ajouter le livre du Catalogue (POST) ou l'en retirer (DELETE) — /books/:book_id/library_entry
    resource :library_entry, only: [:create, :destroy]
    # Marque-page du lecteur pour ce livre (anti-spoiler du chat et de l'Explorer) — PATCH /books/:book_id/bookmark
    resource :bookmark, only: [:update]

    resources :chats, only: [:index, :show, :new, :create] do
      # index   GET  /books/:book_id/chats
      # show    GET  /books/:book_id/chats/:id
      # new     GET  /books/:book_id/chats/new
      # create  POST /books/:book_id/chats
    end
  end

  resources :chats, only: [:destroy] do
    member do
      patch :persona            # Qui répond : Narrateur, Auteur ou un personnage
      patch :spoiler_guard      # Anti-spoiler (marque-page) on/off pour cette conversation
    end

    resources :messages, only: [:create] do
      get :sources, on: :member # Sources d'une réponse, en références dans le livre (tiroir à droite)
    end
    # create  POST /chats/:chat_id/messages
    # sources GET  /chats/:chat_id/messages/:id/sources

    resources :artefacts, only: [:create]
    # create POST /chats/:chat_id/artefacts
  end

  # Roman 2.0 : tableau de bord du pipeline (livres de l'utilisateur et état de leur traitement)
  get "pipeline", to: "pipelines#index"
  # Notifications du lecteur : livre supprimé, demande refusée
  resources :notifications, only: [:index] # GET /notifications
  # Maintenance (administrateur) : demandes de suppression de livres en attente
  get "maintenance", to: "maintenance#index"
  # Traiter une demande de suppression (administrateur) : la voir, supprimer le livre ou refuser
  resources :deletion_requests, only: [:show] do
    member do
      post :approve # supprime le livre, prévient les lecteurs, clôt la demande
      post :refuse  # refuse la demande, prévient le lecteur qui l'a faite
    end
  end
  # Suivi (administrateur) : activité des comptes depuis leur création, fiche d'usage de chaque compte
  resources :monitoring, only: [:index, :show]
  # Transferts (administrateur) : export / import de livres traités entre bases, volume de la base
  resources :transfers, only: [:index, :create, :destroy] do
    collection do
      get :imports                       # liste des imports, rechargée pendant un import
      get "export/:book_id", action: :export, as: :export # fichier d'export d'un livre
    end
    member { post :retry }               # nouvel essai d'un import en échec ou interrompu
  end
  # Roman 2.0 : données JSON de la page du graphe (utilisateurs connectés)
  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      resources :works, only: [] do
        resource :graph, only: [:show]         # entités et liens à dessiner
        resource :exploration, only: [:create] # lot de gestes du lecteur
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
