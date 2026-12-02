# Roman 2.0 : import d'un roman PDF et suivi du pipeline (sans intervention manuelle).
class CorpusVersionsController < ApplicationController
  before_action :set_book

  def index
    @corpus_versions = @book.corpus_versions.includes(:graph_versions)
  end

  def new; end

  def create
    file = params[:pdf]
    unless file.respond_to?(:original_filename) && file.original_filename.to_s.downcase.end_with?(".pdf")
      return redirect_to new_book_corpus_version_path(@book), alert: "Choisis un fichier PDF."
    end

    blob = ActiveStorage::Blob.create_and_upload!(io: file, filename: file.original_filename,
                                                  content_type: "application/pdf")
    Roman::ProcessBookJob.perform_later(@book.id, blob.id)
    redirect_to book_corpus_versions_path(@book), notice: "Import lancé : le roman est traité en arrière-plan."
  end

  private

  def set_book
    @book = current_user.books.find(params[:book_id])
  end
end
