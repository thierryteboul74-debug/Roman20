# Roman 2.0 : pages de lecture du corpus d'un livre (chapitres, graphe, chat RAG).
# Charge @book, @graph (le graphe ACTIF) et @corpus (sa version de corpus) ; sans graphe actif, retour à la page du livre.
module ActiveCorpus
  extend ActiveSupport::Concern

  included do
    before_action :set_active_corpus
  end

  private

  def set_active_corpus
    @book = Book.find(params[:book_id])
    @graph = @book.active_graph_version
    @corpus = @graph&.corpus_version
    return if @corpus

    redirect_to book_path(@book), alert: "Ce livre n'a pas encore été traité : ces pages ne sont pas disponibles."
  end
end
