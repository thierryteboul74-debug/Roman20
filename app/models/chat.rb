class Chat < ApplicationRecord
  DEFAULT_TITLE = "Une page blanche…".freeze

  # Les thèmes proposés pour guider l'utilisateur.
  # focus : ce sur quoi l'IA doit orienter ses questions pour ce thème.
  THEMES = {
    "histoire" => { label: "Découvrir l'histoire",
                    focus: "l'intrigue, les événements marquants, les rebondissements et la fin" },
    "univers" => { label: "Découvrir l'univers",
                   focus: "les lieux, l'époque, l'atmosphère et les règles du monde du livre" },
    "auteur" => { label: "Échanger avec l'auteur",
                  focus: "l'auteur, ses intentions, sa vie et le contexte d'écriture du livre" },
    "personnage" => { label: "Échanger avec un personnage",
                      focus: "les personnages, leurs motivations, leurs relations et leur évolution" },
    "alternative" => { label: "Créer une version alternative",
                       focus: "des scénarios « et si… ? » qui changent un élément de l'histoire" }
  }.freeze

  belongs_to :book
  belongs_to :user

  has_many :messages, dependent: :destroy
  has_many :artefacts, dependent: :destroy

  validates :theme, inclusion: { in: THEMES.keys }, allow_nil: true

  def untitled?
    title.blank? || title == DEFAULT_TITLE || title.start_with?("Conversation du ")
  end

  def theme_label
    THEMES.dig(theme, :label)
  end

  # Les dernières questions proposées (celles de la dernière réponse de l'assistant)
  def current_suggestions
    messages.where(role: "assistant").order(:id).last&.suggestions.presence || []
  end
end
