# Questions de la campagne d'évaluation, proposées comme exemples au lecteur.
# Elles ne valent que pour LEUR livre (clé `book` du fichier) : nil pour les autres.
module Roman
  module EvaluationCampaign
    FILE = Rails.root.join("evaluation/questions_tour_du_monde_v1.yml")

    module_function

    def for(book)
      campaign = YAML.load_file(FILE)
      return unless normalize(campaign["book"]) == normalize(book.title)

      campaign.slice("families", "questions")
    end

    def normalize(title) = I18n.transliterate(title.to_s).downcase.gsub(/[^a-z0-9]+/, " ").strip
  end
end
