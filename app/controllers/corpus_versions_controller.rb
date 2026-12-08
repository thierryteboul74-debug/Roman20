# Roman 2.0 : CONTRÔLE de l'import d'un roman (PDF) et suivi de chaque étape du pipeline.
#   new      -> dépôt du PDF
#   create   -> PDF déjà traité : aucun nouveau traitement ; sinon (ou retraitement demandé d'un corpus produit
#               par un pipeline antérieur, reprocess=1) : analyse gratuite (preview)
# Le PDF n'est jamais conservé : déposé, il reste un fichier temporaire jusqu'à la fin du traitement.
#   preview  -> pages, chapitres détectés, chunks, appels et coût ESTIMÉS ; choix complet / essai partiel
#   launch   -> lance le traitement en arrière-plan (Roman::ProcessBookJob) : appels IA PAYANTS
#   preview et launch revisités (retour arrière du navigateur) : PDF déjà traité ou en cours -> suivi de sa version,
#   sans second lancement payant ; PDF temporaire déjà supprimé -> liste des versions du corpus.
#   waiting  -> page d'attente (extraction du PDF) jusqu'à la création de la version, puis suivi
#   show     -> état et détail des étapes : PDF, nettoyage, structure, chunks, embeddings, résumés, graphe, coûts
#   resume   -> reprend un traitement inachevé (essai partiel, erreur, budget) sans repayer ce qui est fait
#   progress -> panneau de suivi en direct : étape en cours, avancement, temps restant, journal des appels
class CorpusVersionsController < ApplicationController
  STEPS = Roman::CorpusReport::STEP_LABELS.keys.freeze

  before_action :set_book
  before_action :set_corpus, only: %i[show resume progress]
  before_action :set_blob, only: %i[preview launch]

  WAITING_TIMEOUT = 2.minutes # sans version de corpus après ce délai, le lancement a probablement échoué

  def index
    authorize CorpusVersion
    @corpus_versions = @book.corpus_versions.includes(:graph_versions)
    @reports = @corpus_versions.to_h { |corpus| [corpus.id, Roman::CorpusReport.new(corpus)] }
  end

  # ?reprocess=1 : redéposer le PDF d'un corpus produit par un pipeline antérieur, pour le retraiter.
  def new
    authorize CorpusVersion
    @reprocess = params[:reprocess] == "1"
  end

  def create
    authorize CorpusVersion
    file = params[:pdf]
    unless file.respond_to?(:original_filename) && file.original_filename.to_s.downcase.end_with?(".pdf")
      return redirect_to new_book_corpus_version_path(@book), alert: "Choisis un fichier PDF."
    end

    sha = Digest::SHA256.file(file.tempfile.path).hexdigest
    existing = latest_version(sha)
    reprocess = params[:reprocess] == "1" && existing&.outdated_pipeline?
    return redirect_to_processed(existing) if already_processed?(existing, reprocess)

    blob = ActiveStorage::Blob.create_and_upload!(io: file, filename: file.original_filename, content_type: "application/pdf")
    redirect_to preview_book_corpus_versions_path(@book, blob: blob.signed_id, reprocess: ("1" if reprocess))
  end

  def preview
    authorize CorpusVersion
    @reprocess = params[:reprocess] == "1"
    @estimate = @blob.open { |file| Roman::Estimator.call(file.path) }
    existing = latest_version(@estimate.sha256)
    return redirect_to_processed(existing) if already_processed?(existing, @reprocess)

    @budget = AiBudget.current
  end

  def launch
    authorize CorpusVersion
    limit = params[:mode] == "partial" ? params[:limit].to_i.clamp(1, 1000) : nil
    reprocess = params[:reprocess] == "1"
    activate = params[:activate] == "always" || reprocess ? "always" : "auto"
    sha = @blob.open { |file| Digest::SHA256.file(file.path).hexdigest }
    existing = latest_version(sha)
    return redirect_to_processed(existing) if already_processed?(existing, reprocess)

    Roman::ProcessBookJob.perform_later(@book.id, @blob.id, limit, activate, reprocess)
    notice = limit ? "Essai partiel lancé (#{limit} extractions)." : "Traitement complet lancé."
    notice = "Retraitement avec le pipeline actuel : #{notice.downcase}" if reprocess
    redirect_to waiting_book_corpus_versions_path(@book, sha: sha, since: Time.current.to_i), notice: notice
  end

  # La version de corpus n'existe qu'après l'extraction du PDF (quelques secondes) : on attend ici.
  def waiting
    authorize CorpusVersion
    @since = Time.zone.at(params[:since].to_i)
    corpus = @book.corpus_versions.where(source_sha256: params.require(:sha)).order(:version).last
    if corpus && (corpus.created_at >= @since - 5.seconds || CorpusVersion::OPEN_STATUSES.include?(corpus.status))
      return redirect_to book_corpus_version_path(@book, corpus)
    end

    @timed_out = Time.current - @since > WAITING_TIMEOUT
  end

  def show
    authorize CorpusVersion
    @report = Roman::CorpusReport.new(@corpus)
    @progress = Roman::ProgressReport.new(@corpus, report: @report)
    @step = STEPS.include?(params[:step]) ? params[:step] : nil
    load_step_data
  end

  def progress
    authorize CorpusVersion
    @progress = Roman::ProgressReport.new(@corpus)
    render partial: "corpus_versions/progress_frame", locals: { progress: @progress }
  end

  # Le PDF n'est pas conservé : la reprise part de la version de corpus (texte déjà extrait et découpé).
  def resume
    back = params[:from] == "analysis" ? analysis_book_path(@book) : book_corpus_version_path(@book, @corpus)
    unless @corpus.text_ingested?
      return redirect_to back, alert: "Le texte du PDF n'a pas pu être extrait : réimporte le PDF pour recommencer."
    end

    limit = params[:limit].presence&.to_i&.clamp(1, 1000)
    Roman::ResumeCorpusJob.perform_later(@corpus.id, limit)
    redirect_to back, notice: "Reprise lancée#{" (#{limit} extractions)" if limit}."
  end

  private

  def set_book
    @book = current_user.books.find(params[:book_id])
  end

  def set_corpus
    @corpus = @book.corpus_versions.find(params[:id])
  end

  # Le PDF déposé est supprimé à la fin de son traitement (ou après un jour s'il n'a jamais été lancé) : une page
  # d'analyse revisitée ensuite (retour arrière) ne le retrouve plus. Les résultats sont dans la liste des versions.
  def set_blob
    @blob = ActiveStorage::Blob.find_signed!(params.require(:blob))
  rescue ActiveRecord::RecordNotFound, ActiveSupport::MessageVerifier::InvalidSignature
    redirect_to book_corpus_versions_path(@book),
                alert: "Ce PDF n'est plus disponible : un PDF déposé n'est gardé que le temps de son traitement. " \
                       "Les versions traitées sont ci-dessous ; pour un nouveau traitement, redépose le PDF."
  end

  # Dernière version (non échouée) du corpus produite à partir de ce PDF.
  def latest_version(sha)
    @book.corpus_versions.where(source_sha256: sha).where.not(status: "failed").order(:version).last
  end

  # Un PDF n'est traité qu'une fois (traitement terminé ou en cours) ; seule exception : le retraitement
  # demandé d'une version produite par un pipeline antérieur.
  def already_processed?(existing, reprocess)
    existing.present? && !(reprocess && existing.outdated_pipeline?)
  end

  def redirect_to_processed(existing)
    redirect_to book_corpus_version_path(@book, existing),
                notice: "Ce PDF a déjà été traité (version #{existing.version}) : aucun nouveau traitement."
  end

  # Données propres à l'étape affichée (calculées seulement pour elle).
  def load_step_data
    case @step
    when "chunks"
      @chapters = @corpus.chapters.to_a
      @chapter = @chapters.find { |c| c.id == params[:chapter_id].to_i } || @chapters.find { |c| !c.preamble? } || @chapters.first
      @macros = @chapter ? @corpus.chunks.macro.where(chapter: @chapter).order(:position).includes(children: :children) : []
    when "embeddings"
      embedded = @corpus.chunks.micro.where.not(embedding: nil)
      @sample = embedded.find_by(id: params[:chunk_id]) || embedded.order(:position).offset(params[:offset].to_i).first
      @neighbors = @sample ? @sample.nearest_neighbors(:embedding, distance: "cosine").where(corpus_version_id: @corpus.id).first(5) : []
    when "resumes"
      @synopsis = @corpus.corpus_summaries.book.order(:id).last
      @chapter_summaries = @corpus.corpus_summaries.chapters.includes(chapter: :children)
      @macro_summaries = @corpus.corpus_summaries.macros.includes(chunk: :chapter).sort_by { |s| s.chunk.start_char }
    when "graphe"
      @graph = @report.graphs.find { |g| g.id == params[:graph_id].to_i } || @report.graph
      load_graph_data if @graph
    end
  end

  def load_graph_data
    @entity_types = @graph.entities.group(:entity_type).count
    @predicates = @graph.relations.joins(:predicate).group("predicates.label").count.sort_by { |_, n| -n }
    @top_entities = @graph.entities.joins(:entity_mentions).group(:id).order(Arel.sql("COUNT(entity_mentions.id) DESC"))
                          .limit(15).pluck(:name, :entity_type, Arel.sql("COUNT(entity_mentions.id)"))
    @confidence = @graph.relations.group(Arel.sql("width_bucket(confidence_score, 0, 100, 5)")).count.sort.to_h
    @sample_relations = @graph.relations.includes(:subject_entity, :object_entity, :predicate, :relation_evidences)
                              .order(confidence_score: :desc).limit(12)
  end
end
