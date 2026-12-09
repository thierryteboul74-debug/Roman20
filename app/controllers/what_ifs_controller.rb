# Roman 2.0, What If (première version utilisable, CLAUDE.md § 4.6 « Ordre de travail révisé ») :
#   show      GET  /books/:book_id/what_if                     embranchements en mots simples + ton idée + scénarios
#   event     GET  /books/:book_id/what_if/events/:key         « Dans le roman » + « Et si… ? » prérempli (turbo-frame)
#   create    POST /books/:book_id/what_if/scenarios           divergence -> scénario, analyse en arrière-plan
#   scenario  GET  /books/:book_id/what_if/scenarios/:id       conséquences d'abord, puis 3 hypothèses ; récit à droite
#   choose    POST /books/:book_id/what_if/scenarios/:id/choose  version choisie -> récit, écrit dans le panneau du scénario
# Ouvert aux lecteurs comme l'Explorer (graphe actif finalisé). L'arc (Backbone) n'est jamais montré : il sert à
# choisir les embranchements proposés et à donner au modèle la suite de l'histoire.
class WhatIfsController < ApplicationController
  include ActiveCorpus

  before_action :set_arc
  before_action :set_scenario, only: %i[scenario choose]

  def show
    enter_universe(@book)
    @scenarios = Roman::WhatIf::Scenario.for_book(current_user, @book)
    @selected = @arc.find(params[:event])
  end

  def event
    @node = @arc.find(params[:key]) or return head(:not_found)
    render partial: "what_ifs/event", locals: { arc: @arc, node: @node, question: params[:question].to_s.squish.truncate(400).presence }
  end

  def create
    node = @arc.find(params[:event_key])
    divergence = params[:divergence].to_s.squish.truncate(400)
    if node.nil? || divergence.length < 8
      return redirect_to book_what_if_path(@book, event: node&.stable_key),
                         alert: "Écris ce qui change, par exemple : « Et si Fogg manquait le train ? »"
    end

    scenario = Roman::WhatIf::Scenario.start!(user: current_user, book: @book, node: node, divergence: divergence)
    Roman::WhatIfConsequencesJob.perform_later(scenario.id)
    redirect_to scenario_book_what_if_path(@book, scenario)
  end

  def scenario
    enter_universe(@book)
    @node = @arc.find(@scenario.event_key)
    @messages = @scenario.chat.messages.order(:created_at)
  end

  def choose
    index = Integer(params[:hypothesis], exception: false)
    unless @scenario.ready? && index && @scenario.hypotheses[index]
      return redirect_to scenario_book_what_if_path(@book, @scenario), alert: "Choisis une des trois hypothèses."
    end

    start_story!(index) unless @scenario.started?
    redirect_to scenario_book_what_if_path(@book, @scenario)
  end

  private

  def set_arc
    @arc = Roman::WhatIf::Arc.new(@book, user: current_user)
  end

  def set_scenario
    chat = current_user.chats.alternatives.where(book: @book).find(params[:id])
    @scenario = Roman::WhatIf::Scenario.new(chat)
    raise ActiveRecord::RecordNotFound if @scenario.data.empty?
  end

  # Premier message : la divergence et l'hypothèse ; le conteur reçoit en plus l'état de la branche (ChatResponseJob).
  def start_story!(index)
    @scenario.update!(hypothesis: index)
    hypothesis = @scenario.hypotheses[index]
    chat = @scenario.chat
    chat.messages.create!(role: "user", content: "#{@scenario.divergence}\n\nVersion choisie : #{hypothesis['title']}.")
    assistant = chat.messages.create!(role: "assistant", content: "", persona: {})
    ChatResponseJob.perform_later(assistant.id)
  end
end
