# Roman 2.0 : l'analyse d'un roman vue par le LECTEUR (page books#analysis).
# Traduit Roman::ProgressReport (vocabulaire technique) en étapes compréhensibles, avec une
# progression globale pondérée par la durée relative de chaque étape, puis expose le résultat :
# synopsis, personnages, lieux, thèmes et chapitres résumés. Lecture seule, aucun appel IA.
module Roman
  class ReaderAnalysis
    Step = Struct.new(:key, :label, :description, :state, :done, :total, keyword_init: true)

    # clé de phase (ProgressReport) => [libellé, explication, poids dans la barre globale]
    STEPS = {
      "texte" => ["Lecture du roman",
                  "Extraction du texte, repérage des chapitres et découpage du récit en passages.", 5],
      "embeddings" => ["Indexation des passages",
                       "Chaque passage devient retrouvable par son sens, pas seulement par ses mots.", 10],
      "resumes" => ["Résumés", "Un résumé par chapitre et par épisode, puis un synopsis de tout le roman.", 25],
      "graphe" => ["Personnages, lieux et relations",
                   "Qui fait quoi, où et avec qui : le roman est lu passage par passage.", 55],
      "finalisation" => ["Mise en ordre", "Les personnages cités sous plusieurs noms sont rassemblés.", 5]
    }.freeze

    START_TIMEOUT = 3.minutes # sans version de corpus après ce délai, l'analyse n'a pas pu démarrer

    attr_reader :book, :corpus

    def initialize(book)
      @book = book
      versions = book.corpus_versions.to_a
      @corpus = versions.reverse.find { |c| c.status != "failed" } || versions.last
      @progress = ProgressReport.new(@corpus) if @corpus
    end

    # :starting (PDF en cours de lecture), :running, :paused (reprise possible), :failed, :finished
    def status
      @status ||= if @corpus.nil?
                    Time.current - book.created_at > START_TIMEOUT ? :failed : :starting
                  elsif @corpus.status == "failed"
                    :failed
                  else
                    @progress.status
                  end
    end

    def finished? = status == :finished

    # Analyse en train de tourner (PDF en cours de lecture ou écritures récentes) : seule situation
    # où la progression est affichée sur la page du livre et dans la navbar.
    def in_progress? = %i[starting running].include?(status)

    # Analyses en cours pour les livres de la bibliothèque d'un utilisateur. Candidats : livres avec une
    # version de corpus ou tout juste créés, sans graphe actif finalisé (analyse pas encore terminée).
    def self.in_progress(user)
      done = GraphVersion.where(activation_state: "active", status: "finalized").select(:book_id)
      user.books.where(id: CorpusVersion.select(:book_id)).or(user.books.where(created_at: START_TIMEOUT.ago..))
          .where.not(id: done).order(:created_at)
          .map { |book| new(book) }.select(&:in_progress?)
    end

    def resumable?
      @corpus.present? && @corpus.status != "failed" && @corpus.pdf.attached? && %i[paused failed].include?(status)
    end

    def problem_message
      if @corpus.nil?
        return "L'analyse n'a pas pu démarrer : le PDF est peut-être illisible. Réimporte-le pour réessayer."
      end
      return @corpus.error_message.presence || "L'analyse a échoué." if @corpus.status == "failed"

      @progress.problem_message || "L'analyse s'est arrêtée avant la fin."
    end

    # Avant la création de la version de corpus, seule la lecture du PDF est en cours.
    def steps
      phases = @progress ? @progress.phases.index_by(&:key) : {}
      @steps ||= STEPS.map.with_index do |(key, (label, description, _)), index|
        phase = phases[key] || ProgressReport::Phase.new(key: key, done: 0, total: 1,
                                                         state: index.zero? ? :current : :pending)
        Step.new(key: key, label: label, description: description, state: phase.state,
                 done: phase.done, total: phase.total)
      end
    end

    def current_step = steps.find { |s| s.state == :current }

    # Progression globale (0-100), pondérée par le poids de chaque étape.
    def percent
      return 100 if finished?
      return 1 unless @progress

      phases = @progress.phases
      total = phases.sum { |phase| STEPS.fetch(phase.key).last * fraction(phase) }
      total.round.clamp(1, 99)
    end

    def remaining_seconds = @progress&.remaining_seconds
    def elapsed_seconds = @progress ? @progress.elapsed_seconds : (Time.current - book.created_at).to_i

    # ---------- Résultat de l'analyse ----------

    def pages = @corpus.chunks.maximum(:page_end) || book.page_number
    def chapters = (@chapters ||= @corpus.chapters.reject(&:preamble?))
    def passages_count = @corpus.chunks.micro.count

    def synopsis = (@synopsis ||= @corpus.corpus_summaries.book.order(:id).last)

    def synopsis_characters
      Array(synopsis&.structured&.dig("characters")).select { |c| c.is_a?(Hash) && c["name"].present? }
    end

    def themes = Array(synopsis&.structured&.dig("themes")).compact_blank

    # Dernier résumé de chaque chapitre (un nouveau prompt crée de nouvelles lignes), dans l'ordre du récit.
    def chapter_summaries
      @corpus.corpus_summaries.chapters.includes(:chapter).order(:id)
             .index_by(&:chapter_id).values
             .reject { |s| s.chapter&.preamble? }
             .sort_by { |s| s.chapter&.position.to_i }
    end

    def graph
      @graph ||= book.active_graph_version || @corpus.graph_versions.where(status: "finalized").order(:id).last
    end

    # Entités les plus citées d'un type donné : [[nom, description, nombre de mentions], …]
    def top_entities(type, limit)
      return [] unless graph

      graph.entities.where(entity_type: type).joins(:entity_mentions).group(:id)
           .order(Arel.sql("COUNT(entity_mentions.id) DESC")).limit(limit)
           .pluck(:name, :description, Arel.sql("COUNT(entity_mentions.id)"))
    end

    private

    def fraction(phase)
      return 1.0 if phase.state == :done

      (phase.percent || 0) / 100.0
    end
  end
end
