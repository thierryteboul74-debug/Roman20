# Roman 2.0 : reprend un traitement inachevé (essai partiel, erreur, budget atteint, serveur redémarré) à partir
# de la version de corpus, SANS le PDF (non conservé) : seules les étapes manquantes sont faites et payées.
#   limit : nombre maximal d'extractions du graphe (essai partiel) ; nil = traitement complet
module Roman
  class ResumeCorpusJob < ApplicationJob
    queue_as :default

    def perform(corpus_id, limit = nil)
      corpus = CorpusVersion.find(corpus_id)
      result = Roman::Pipeline.resume!(corpus: corpus, extraction_limit: limit,
                                       log: ->(message) { Rails.logger.info("[Roman::Pipeline] #{message}") })
      # Fiche du livre : description tirée du synopsis, puis passage à l'état « prêt » si la fiche est complète.
      Roman::Catalog::BookSheet.after_pipeline!(corpus.book) if result.status == :ready
    rescue Roman::Pipeline::NoText
      Rails.logger.info("[Roman::Pipeline] corpus ##{corpus_id} : PDF sans texte exploitable")
    end
  end
end
