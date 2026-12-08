class Chat < ApplicationRecord
  DEFAULT_TITLE = "Une page blanche…".freeze

  # Les thèmes proposés pour guider l'utilisateur.
  # focus : ce sur quoi l'IA doit orienter ses questions pour ce thème.
  # Thème sélectionné par défaut dans les conversations classiques.

  MODES = %w[discussion alternative].freeze

  # setup["origin"] : conversation commencée dans le chat de l'Explorer (GraphsController#explorer_chat)
  EXPLORER_ORIGIN = "explorer".freeze

  # Les types d'altération de la catégorie « Et si… ».
  # rules : les consignes données à l'IA pour ce type ; example : un exemple de point de départ.
  ALTERATION_TYPES = {
    "tete" => {
      label: "Dans la tête de…",
      description: "Vivre une scène depuis les pensées d'un personnage : ce qu'il pense, et comment il le pense.",
      example: "Entre dans la tête de Javert sur le pont",
      rules: <<~RULES
        Écris à la première personne, comme le monologue intérieur du personnage choisi :
        ce qu'il pense, ce qu'il ressent et comment il le pense, dans sa voix et avec le vocabulaire de son époque.
        Le personnage ne sait que ce qu'il sait à ce moment de l'histoire.
        Termine chaque passage par une citation Markdown « > **Ce que dit vraiment le livre :** … »
        qui sépare clairement le texte original de ton interprétation.
      RULES
    },
    "evenement" => {
      label: "Un événement",
      description: "Changer l'issue d'un moment précis de l'histoire et découvrir les conséquences.",
      example: "Et si Alice ne buvait pas la potion ?",
      rules: <<~RULES
        Raconte la scène telle qu'elle se déroule autrement, puis ses conséquences, de façon logique et plausible.
        Les autres personnages gardent leur caractère et le monde garde ses règles.
      RULES
    },
    "personnalite" => {
      label: "Une personnalité",
      description: "Changer un trait de caractère d'un personnage et voir comment tout bascule.",
      example: "Et si la Reine de cœur était douce et patiente ?",
      rules: <<~RULES
        Réécris des scènes connues avec le personnage changé et montre comment ses décisions diffèrent.
        Seul ce trait de caractère change : l'époque, le monde et les autres personnages restent fidèles au livre.
      RULES
    }
  }.freeze

  # Types proposés pour une NOUVELLE histoire alternative. « Dans la tête de… » n'est plus proposé : parler avec un
  # personnage, limité à ce qu'il sait, est désormais la persona « Personnage » du chat (Roman::Rag::Perspective).
  # Les conversations existantes de ce type restent valides et consultables.
  OFFERED_ALTERATION_TYPES = ALTERATION_TYPES.except("tete").freeze

  belongs_to :book
  belongs_to :user

  has_many :messages, dependent: :destroy
  has_many :artefacts, dependent: :destroy
  validates :mode, inclusion: { in: MODES }
  validates :alteration_type, inclusion: { in: ALTERATION_TYPES.keys }, allow_nil: true

  scope :discussions, -> { where(mode: "discussion") }
  scope :alternatives, -> { where(mode: "alternative") }

  def alternative?
    mode == "alternative"
  end

  def explorer?
    setup["origin"] == EXPLORER_ORIGIN
  end

  def alteration
    ALTERATION_TYPES[alteration_type]
  end

  # Ex. : "Dans la tête de…"
  def alteration_label
    alteration && alteration[:label]
  end

  def untitled?
    title.blank? || title == DEFAULT_TITLE || title.start_with?("Conversation du ")
  end

  # Les pistes à afficher : celles de la dernière réponse de l'assistant,
  # ou, pour une histoire alternative pas encore commencée, ses points de départ.
  # Retourne les suggestions adaptées à l'état de la conversation.
  def current_suggestions
    last_answer = messages.where(role: "assistant").order(:id).last

    # Suggestions générées après la dernière réponse.
    return last_answer.suggestions if last_answer&.suggestions.present?

    # Aucune suggestion pendant la génération d'une réponse.
    return [] if last_answer.present?

    # Premières suggestions selon le mode de conversation.
    if alternative?
      Array(setup["starters"])
    else
      Array(setup["discovery_questions"])
    end
  end
end
