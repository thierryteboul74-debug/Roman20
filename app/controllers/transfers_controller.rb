# Transferts (administrateur) — GET /transfers. Partager des livres traités d'une base à l'autre sans repayer le
# pipeline : export d'un livre (fichier .roman.json.gz), import d'un export en arrière-plan (Roman::ImportBookJob),
# et volume de la base face à son plafond (Heroku : 1 Go), livre par livre.
class TransfersController < ApplicationController
  before_action { authorize :transfer, :index? } # toute la page : administrateurs (TransferPolicy)
  before_action :set_upload, only: %i[retry destroy]

  def index
    @footprint = Roman::DatabaseFootprint.call
    # Tout livre qui occupe la base (exportable ou non : import interrompu, graphe pas encore actif…)
    @books = Book.where(id: @footprint.lines.map { |line| line.book.id })
                 .includes(:author, :active_graph_version, :active_narrative_backbone).order(:title)
    @uploads = Roman::Transfer::Upload.all
  end

  # Liste des imports (turbo-frame) : rechargée tant qu'un import est en attente ou en cours.
  def imports
    render partial: "transfers/imports", locals: { uploads: Roman::Transfer::Upload.all, refresh: true }
  end

  # Fichier d'export du livre, produit à la demande (quelques secondes, lecture seule).
  def export
    book = Book.find(params[:book_id])
    path = Rails.root.join("tmp/roman_exports/admin-#{SecureRandom.hex(6)}#{Roman::Transfer::EXTENSION}").to_s
    Roman::Transfer::Exporter.call(book: book, path: path)
    send_data File.binread(path), filename: Roman::Transfer.filename(book), type: Roman::Transfer::Upload::CONTENT_TYPE
  rescue Roman::Transfer::Error => e
    redirect_to transfers_path, alert: "Export impossible : #{e.message}."
  ensure
    FileUtils.rm_f(path) if path
  end

  def create
    file = params[:file]
    return redirect_to(transfers_path, alert: "Choisir un fichier d'export à importer.") if file.blank?

    upload = Roman::Transfer::Upload.create!(file: file, user: current_user)
    Roman::ImportBookJob.perform_later(upload.id)
    redirect_to transfers_path, notice: "« #{upload.filename} » reçu : l'import se poursuit en arrière-plan."
  rescue Roman::Transfer::Error => e
    redirect_to transfers_path, alert: "Import impossible : #{e.message}."
  end

  def retry
    @upload.retry!
    redirect_to transfers_path, notice: "Nouvel essai d'import pour « #{@upload.filename} »."
  rescue Roman::Transfer::Error => e
    redirect_to transfers_path, alert: "#{e.message.upcase_first}."
  end

  def destroy
    @upload.remove!
    redirect_to transfers_path, notice: "« #{@upload.filename} » retiré de la liste.", status: :see_other
  rescue Roman::Transfer::Error => e
    redirect_to transfers_path, alert: "#{e.message.upcase_first}.", status: :see_other
  end

  private

  def set_upload
    @upload = Roman::Transfer::Upload.find(params[:id])
  end
end
