# Roman 2.0, Narrative Backbone (WI-1b) : inspection INTERNE du registre des événements d'un livre, pour la
# validation humaine du pilote (docs/NARRATIVE_BACKBONE_PHASE0.md). Ordre du récit ou de l'histoire, statuts,
# participants, citations du texte. Réservé aux administrateurs : la machinerie du Backbone n'est jamais montrée
# aux lecteurs (CLAUDE.md § 2.2). Lecture seule, aucun appel IA.
class BackbonesController < ApplicationController
  include ActiveCorpus

  ORDERS = %w[narrative story].freeze
  # Filtres de relecture : ce qui demande un regard humain en priorité.
  FILTERS = {
    "all" => ->(_event) { true },
    "proposed" => ->(event) { event.validation_status == "proposed" },
    "corrected" => ->(event) { event.sources["verification"] == "corrected" },
    "rejected" => ->(event) { event.validation_status == "rejected" },
    "flashback" => lambda(&:flashback?),
    "unresolved" => ->(event) { event.sources["unresolved"].present? }
  }.freeze

  # GET /books/:book_id/backbone (?backbone_id=ID : un autre backbone du livre ; ?order=story ; ?filter=proposed…)
  def show
    @backbones = @book.narrative_backbones.where(status: "finalized").order(version: :desc).to_a
    @backbone = @backbones.find { |b| b.id == params[:backbone_id].to_i } ||
                @book.active_narrative_backbone || @backbones.first
    @order = ORDERS.include?(params[:order]) ? params[:order] : "narrative"
    @filter = FILTERS.key?(params[:filter]) ? params[:filter] : "all"
    events = @backbone ? load_events : []
    @counts = FILTERS.transform_values { |test| events.count(&test) }
    @canon = events.count { |event| %w[verified human_validated].include?(event.validation_status) }
    @events = events.select(&FILTERS.fetch(@filter))
    @by_key = events.index_by(&:stable_key)
  end

  private

  def authorize_corpus_exploration = authorize(:corpus_exploration, :show?)

  def load_events
    @backbone.narrative_events
             .includes(:chapter, :episode_chunk, narrative_participants: :entity, narrative_evidences: :chunk)
             .order(@order == "story" ? :story_order : :narrative_order).to_a
  end
end
