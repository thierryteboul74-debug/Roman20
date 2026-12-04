# Roman 2.0 : tableau de bord du pipeline. Livres de la bibliothèque de l'utilisateur, avec l'état de leur
# dernière version de corpus ; chaque livre mène à l'écran de contrôle de l'import (corpus_versions).
class PipelinesController < ApplicationController
  def index
    authorize CorpusVersion, :index?
    @books = current_user.books.includes(:author, :corpus_versions).order(:title)
    @reports = @books.to_h { |book| [book.id, book.corpus_versions.last&.then { |c| Roman::CorpusReport.new(c) }] }
    @budget = AiBudget.current
  end
end
