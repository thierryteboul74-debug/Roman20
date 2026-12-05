# Roman 2.0 : chat RAG, réponses fondées sur le livre et citant leurs sources. Séparé des conversations
# classiques (ChatsController). La réponse est calculée par RagAnswerJob ; la page attend avec un turbo-frame.
class RagChatsController < ApplicationController
  include ActiveCorpus

  before_action :set_chat, only: %i[show ask pending]
  before_action :set_question, only: %i[create ask]

  # GET /books/:book_id/rag_chats : poser une question, exemples, conversations précédentes
  def index
    @chats = rag_chats.order(updated_at: :desc)
    @campaign = Roman::EvaluationCampaign.for(@book)
  end

  def show
    @turns = RagTurn.for(@chat)
  end

  # POST /books/:book_id/rag_chats : nouvelle conversation. Une question déjà résolue sur ce livre est resservie
  # gratuitement, sauf avec fresh=1 (« Régénérer »).
  def create
    chat = rag_chats.create!(title: @question.truncate(80))
    chat.ask_later(@question, fresh: fresh?)
    redirect_to book_rag_chat_path(@book, chat), status: :see_other
  end

  # POST /books/:book_id/rag_chats/:id/ask : question de suivi
  def ask
    started = @chat.ask_later(@question, fresh: fresh?)
    flash[:alert] = "Une réponse est déjà en cours de préparation." unless started
    redirect_to book_rag_chat_path(@book, @chat), status: :see_other
  end

  # GET /books/:book_id/rag_chats/:id/pending : contenu du turbo-frame d'attente
  def pending
    render partial: "rag_chats/pending", locals: { chat: @chat }
  end

  private

  def rag_chats = current_user.chats.rag.where(book: @book)

  def set_chat
    @chat = rag_chats.find(params[:id])
  end

  def set_question
    @question = params[:question].to_s.strip
    return if @question.present?

    redirect_back_or_to book_rag_chats_path(@book), alert: "Écrivez une question.", status: :see_other
  end

  def fresh? = params[:fresh] == "1"
end
