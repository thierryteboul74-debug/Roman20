# Une VERSION DU CORPUS d'un livre : un import de PDF avec son texte, ses chapitres, ses chunks
# et ses embeddings. Cycle : importing -> chunking -> embedding -> sealed (ou failed).
# Une version scellée est définitive (triggers PostgreSQL).
# Le PDF source n'est PAS conservé : seuls son nom et son empreinte (source_sha256) le sont, avec le résultat
# des traitements. Le fichier ne vit que le temps de l'import (blob temporaire supprimé par ProcessBookJob).
class CorpusVersion < ApplicationRecord
  STATUSES = %w[importing chunking embedding sealed failed].freeze
  OPEN_STATUSES = %w[importing chunking embedding].freeze

  belongs_to :book
  belongs_to :ingestion_run, class_name: "PipelineRun", foreign_key: :pipeline_run_id, optional: true

  has_many :chapters, -> { order(:position) }
  has_many :corpus_summaries
  has_many :chunks
  has_many :pipeline_runs
  has_many :graph_versions

  validates :status, inclusion: { in: STATUSES }
  validates :source_sha256, format: { with: /\A[0-9a-f]{64}\z/ }

  # K6 : crée la version ET son run d'ingestion dans le bon ordre, dans une transaction.
  def self.start_ingestion!(book:, source_filename:, source_sha256:)
    transaction do
      corpus = create!(book: book, version: next_version_for(book),
                       source_filename: source_filename, source_sha256: source_sha256)
      run = PipelineRun.create!(book: book, corpus_version: corpus, kind: "ingestion",
                                embedding_model: RomanAi.config.embeddings.model,
                                ai_config: RomanAi.snapshot, started_at: Time.current)
      corpus.update!(ingestion_run: run)
      corpus
    end
  end

  def self.next_version_for(book)
    (where(book: book).maximum(:version) || 0) + 1
  end

  # Le corpus a-t-il été produit par une version antérieure de l'extraction, du nettoyage ou du découpage ?
  # (NULL pour cleaning_version = corpus antérieur à la migration 028, nettoyage /3 ou plus ancien.)
  def outdated_pipeline?
    Roman::Ingestion::Importer.pipeline_signature.any? { |column, value| self[column] != value }
  end

  # Texte extrait et découpé (statut « embedding » ou « sealed ») : la suite du traitement (embeddings,
  # résumés, graphe) ne lit que la base, elle peut donc reprendre sans le PDF.
  def text_ingested? = %w[embedding sealed].include?(status)

  def locked?
    !OPEN_STATUSES.include?(status_in_database)
  end

  # Scelle la version (tous les micro-chunks doivent avoir leur embedding) et clôt le run d'ingestion.
  def seal!
    embeddings = RomanAi.config.embeddings
    transaction do
      lock! # verrou de la ligne en premier (K2)
      update!(status: "sealed", embedding_provider: embeddings.provider,
              embedding_model: embeddings.model, embedding_dimensions: embeddings.dimensions)
      ingestion_run.succeed!
    end
  rescue StandardError
    restore_attributes
    raise
  end

  def fail!(message)
    transaction do
      update!(status: "failed", error_message: message)
      ingestion_run&.fail!(message) if ingestion_run&.open?
    end
  end
end
