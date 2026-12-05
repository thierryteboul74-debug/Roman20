# Roman 2.0 : compléments d'une réponse du chat RAG (chronologie, itinéraire, avis). :id = message de l'assistant,
# toujours cherché dans les conversations du lecteur connecté.
class RagAnswersController < ApplicationController
  before_action :set_use

  FEEDBACK = { "up" => 1, "down" => -1, "none" => nil }.freeze

  def timeline
    @items = Array(@use.answer_record.payload["timeline"])
  end

  def itinerary
    @items = Array(@use.answer_record.payload["itinerary"])
  end

  # PATCH …/feedback?value=up|down|none : une réponse jugée mauvaise est retirée du partage, jamais supprimée
  def feedback
    return head :unprocessable_entity unless FEEDBACK.key?(params[:value])

    @use.give_feedback!(FEEDBACK[params[:value]])
    render partial: "rag_answers/feedback", locals: { book: @book, use: @use }
  end

  private

  def set_use
    @book = Book.find(params[:book_id])
    @use = AnswerRecordUse.joins(:chat).merge(current_user.chats.where(book: @book))
                          .find_by!(message_id: params[:id])
  end
end
