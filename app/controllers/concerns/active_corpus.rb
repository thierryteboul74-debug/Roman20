# Roman 2.0 : pages de lecture du corpus d'un livre (graphe, carte d'exploration, fiches d'entités, chapitres).
# Explorer : ouvert aux lecteurs si le graphe actif est finalisé (CorpusExplorationPolicy#explore?) ;
# les chapitres restent réservés aux administrateurs (ChaptersController).
# Charge @book, @graph (le graphe ACTIF) et @corpus (sa version de corpus) ; sans graphe actif, retour à la page du livre.
module ActiveCorpus
  extend ActiveSupport::Concern

  included do
    before_action :set_active_corpus
    before_action :authorize_corpus_exploration
  end

  private

  def authorize_corpus_exploration = authorize(@book, :explore?, policy_class: CorpusExplorationPolicy)

  # Parmi les questions déjà posées, celles dont la conversation du chat du livre existe encore.
  def reader_chat_ids(questions)
    current_user.chats.where(book: @book, mode: "discussion", id: questions.pluck(:chat_id).compact).ids
  end

  def set_active_corpus
    @book = Book.visible_to(current_user).find(params[:book_id])
    @graph = @book.active_graph_version
    @corpus = @graph&.corpus_version
    return if @corpus

    redirect_to book_path(@book), alert: "Ce livre n'a pas encore été traité : ces pages ne sont pas disponibles."
  end
end
