# Roman 2.0 : CONTRÔLE de l'import d'un roman (PDF) et suivi de chaque étape du pipeline.
#   new      -> dépôt du PDF
#   create   -> PDF déjà traité : aucun nouveau traitement (on rattache le PDF s'il manquait) ;
#               sinon : analyse gratuite (preview)
#   preview  -> pages, chapitres détectés, chunks, appels et coût ESTIMÉS ; choix complet / essai partiel
#   launch   -> lance le traitement en arrière-plan (Roman::ProcessBookJob) : appels IA PAYANTS
#   waiting  -> page d'attente (extraction du PDF) jusqu'à la création de la version, puis suivi
#   show     -> état et détail des étapes : PDF, nettoyage, structure, chunks, embeddings, résumés, graphe, coûts
#   resume   -> reprend un traitement inachevé (essai partiel, erreur, budget) sans repayer ce qui est fait
#   progress -> panneau de suivi en direct : étape en cours, avancement, temps restant, journal des appels
class CorpusVersionsController < ApplicationController
  STEPS = Roman::CorpusReport::STEP_LABELS.keys.freeze

  before_action :set_book
  before_action :set_corpus, only: %i[show resume progress]

  WAITING_TIMEOUT = 2.minutes # sans version de corpus après ce délai, le lancement a probablement échoué

  def index
    authorize CorpusVersion
    @corpus_versions = @book.corpus_versions.includes(:graph_versions)
    @reports = @corpus_versions.to_h { |corpus| [corpus.id, Roman::CorpusReport.new(corpus)] }
  end

  def new
    authorize CorpusVersion
  end

  def create
    authorize CorpusVersion
    file = params[:pdf]
    unless file.respond_to?(:original_filename) && file.original_filename.to_s.downcase.end_with?(".pdf")
      return redirect_to new_book_corpus_version_path(@book), alert: "Choisis un fichier PDF."
    end

    sha = Digest::SHA256.file(file.tempfile.path).hexdigest
    existing = @book.corpus_versions.where(source_sha256: sha).where.not(status: "failed").order(:version).last
    blob = ActiveStorage::Blob.create_and_upload!(io: file, filename: file.original_filename, content_type: "application/pdf")
    return already_processed(existing, blob) if existing

    redirect_to preview_book_corpus_versions_path(@book, blob: blob.signed_id)
  end

  def preview
    authorize CorpusVersion
    @blob = find_blob
    @reprocess = params[:reprocess] == "1"
    @estimate = @blob.open { |file| Roman::Estimator.call(file.path) }
    @budget = AiBudget.current
  end

  def launch
    authorize CorpusVersion
    blob = find_blob
    limit = params[:mode] == "partial" ? params[:limit].to_i.clamp(1, 1000) : nil
    reprocess = params[:reprocess] == "1"
    activate = params[:activate] == "always" || reprocess ? "always" : "auto"
    sha = blob.open { |file| Digest::SHA256.file(file.path).hexdigest }
    Roman::ProcessBookJob.perform_later(@book.id, blob.id, limit, activate, reprocess)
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

  def resume
    authorize CorpusVersion
    unless @corpus.pdf.attached?
      return redirect_to book_corpus_version_path(@book, @corpus), alert: "PDF source absent : reprise impossible."
    end

    limit = params[:limit].presence&.to_i&.clamp(1, 1000)
    Roman::ProcessBookJob.perform_later(@book.id, @corpus.pdf.blob.id, limit, "auto", false)
    redirect_to book_corpus_version_path(@book, @corpus), notice: "Reprise lancée#{" (#{limit} extractions)" if limit}."
  end

  private

  def set_book
    @book = current_user.books.find(params[:book_id])
  end

  def set_corpus
    @corpus = @book.corpus_versions.find(params[:id])
  end

  def find_blob
    ActiveStorage::Blob.find_signed!(params.require(:blob))
  end

  # Même PDF (même SHA-256) déjà traité pour ce livre : rien n'est relancé ni repayé.
  def already_processed(corpus, blob)
    if corpus.pdf.attached?
      blob.purge
    else
      attach_without_touch(corpus, blob) # livre importé (roman:import) : on conserve désormais son PDF source
    end
    redirect_to book_corpus_version_path(@book, corpus),
                notice: "Ce PDF a déjà été traité (version #{corpus.version}) : aucun nouveau traitement."
  end

  # `pdf.attach` met à jour corpus_versions.updated_at (touch), ce que le trigger d'immutabilité refuse
  # sur une version scellée : on insère directement la ligne d'attachement, sans modifier le corpus.
  def attach_without_touch(corpus, blob)
    ActiveStorage::Attachment.insert!({ name: "pdf", record_type: corpus.class.polymorphic_name,
                                        record_id: corpus.id, blob_id: blob.id, created_at: Time.current })
  end

  # Données propres à l'étape affichée (calculées seulement pour elle).
  def load_step_data
    case @step
    when "nettoyage"
      @cleaning = Roman::CleaningPreview.for(@corpus)
      @page = params[:page].to_i.clamp(1, [@cleaning.pages.size, 1].max) if @cleaning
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
      @chapter_summaries = @corpus.corpus_summaries.chapters.includes(:chapter)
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
