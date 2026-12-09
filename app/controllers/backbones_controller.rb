# Roman 2.0, Narrative Backbone (WI-1b) : inspection INTERNE du registre des événements d'un livre, pour la
# validation humaine du pilote (docs/NARRATIVE_BACKBONE_PHASE0.md). Ordre du récit ou de l'histoire, statuts,
# participants, citations du texte. Réservé aux administrateurs : la machinerie du Backbone n'est jamais montrée
# aux lecteurs (CLAUDE.md § 2.2). La page n'appelle pas l'IA ; « Construire le Backbone » (create) lance en
# arrière-plan les seules couches manquantes du backbone (fiches, registre, embranchements), à partir du graphe
# actif : l'ingestion n'est jamais relancée, et ce qui a déjà été payé est rejoué gratuitement.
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
  # ?progress=1 : seulement le suivi de la construction en cours (turbo-frame rafraîchi toutes les 5 s).
  def show
    @building = building_backbone
    return render(partial: "backbones/progress_frame", locals: { book: @book, backbone: @building }) if params[:progress]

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
    @branch_points = @backbone ? @backbone.narrative_branch_points.includes(narrative_event: :chapter).order(:rank).to_a : []
  end

  # POST /books/:book_id/backbone : construit (ou complète) le backbone du graphe actif avec les couches par défaut
  # (narrative.layers). Un seul traitement à la fois par livre ; une construction arrêtée (plus aucune activité,
  # serveur redémarré) se relance et reprend là où elle s'était arrêtée, sans repayer les appels déjà faits.
  def create
    building = building_backbone
    if building && !Roman::Narrative::BuildProgress.new(building).stalled?
      return redirect_to book_backbone_path(@book), notice: "Le Backbone est déjà en cours de construction."
    end

    Roman::BuildBackboneJob.perform_later(@graph.id, "auto")
    redirect_to book_backbone_path(@book),
                notice: "Construction du Backbone lancée en arrière-plan (quelques minutes). Cette page se met à jour."
  end

  private

  def authorize_corpus_exploration = authorize(:corpus_exploration, :show?)

  def building_backbone
    @book.narrative_backbones.where(status: NarrativeBackbone::OPEN_STATUSES).order(:id).last
  end

  def load_events
    @backbone.narrative_events
             .includes(:chapter, :episode_chunk, narrative_participants: :entity, narrative_evidences: :chunk)
             .order(@order == "story" ? :story_order : :narrative_order).to_a
  end
end
