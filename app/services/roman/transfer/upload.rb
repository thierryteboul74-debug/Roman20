# Fichier d'export déposé par un administrateur (page Transferts), en attente, en cours ou au terme de son import
# (Roman::ImportBookJob). Pas de table dédiée (aucune migration) : c'est un blob Active Storage non attaché, et
# l'état de l'import est noté dans ses métadonnées (clé "roman_transfer").
#   queued -> running -> imported | up_to_date | failed
# Import réussi ou « déjà à jour » : le fichier est effacé du stockage, la ligne reste comme historique jusqu'à ce
# que l'administrateur la retire. Échec : le fichier est gardé pour pouvoir réessayer.
# Heroku : le stockage local est éphémère et propre au dyno ; un fichier perdu (redémarrage) est signalé.
module Roman
  module Transfer
    class Upload
      KEY = "roman_transfer".freeze
      CONTENT_TYPE = "application/gzip".freeze
      # Import « en cours » sans nouvelles depuis ce délai : interrompu (dyno redémarré pendant l'import).
      STALE_AFTER = 30.minutes
      PENDING_STATES = %w[queued running].freeze
      DONE_STATES = %w[imported up_to_date].freeze

      attr_reader :blob

      def self.scope = ActiveStorage::Blob.unattached.where("active_storage_blobs.metadata LIKE ?", %(%"#{KEY}"%))
      def self.all = scope.order(created_at: :desc).map { |blob| new(blob) }
      def self.find(id) = new(scope.find(id))
      def self.find_by(id:) = scope.find_by(id: id)&.then { |blob| new(blob) }

      def self.create!(file:, user:)
        name = File.basename(file.original_filename.to_s)
        raise Error, "choisir un fichier d'export Roman 2.0 (nom en #{EXTENSION})" unless name.end_with?(EXTENSION)

        blob = ActiveStorage::Blob.create_and_upload!(
          io: file, filename: name, content_type: CONTENT_TYPE, identify: false,
          metadata: { KEY => { "state" => "queued", "user_id" => user.id, "queued_at" => Time.current.iso8601 } }
        )
        new(blob)
      end

      def initialize(blob)
        @blob = blob
      end

      delegate :id, :filename, :byte_size, :created_at, to: :blob
      def to_param = id.to_s # retry_transfer_path(upload), transfer_path(upload)

      def info = blob.metadata.fetch(KEY, {})
      def state = info["state"]
      def message = info["message"]
      def book = (Book.find_by(id: info["book_id"]) if info["book_id"])
      def finished_at = info["finished_at"]&.then { |time| Time.zone.parse(time) }

      def pending? = PENDING_STATES.include?(state) && !stalled?
      def stalled? = state == "running" && Time.zone.parse(info["started_at"].to_s).to_i < STALE_AFTER.ago.to_i
      def file_present? = blob.service.exist?(blob.key)
      def retryable? = (state == "failed" || stalled?) && file_present?
      def removable? = !pending?

      def start!
        write!("state" => "running", "started_at" => Time.current.iso8601)
      end

      # state : imported, up_to_date ou failed. Un import abouti n'a plus besoin de son fichier.
      def finish!(state, message:, book_id: nil)
        write!("state" => state, "message" => message.to_s.truncate(500), "book_id" => book_id,
               "finished_at" => Time.current.iso8601)
        blob.service.delete(blob.key) if DONE_STATES.include?(state)
      end

      def retry!
        raise Error, "ce fichier ne peut pas être réimporté : le déposer à nouveau" unless retryable?

        write!("state" => "queued", "message" => nil, "queued_at" => Time.current.iso8601)
        Roman::ImportBookJob.perform_later(id)
      end

      def remove!
        raise Error, "import en cours : attendre sa fin avant de retirer ce fichier" unless removable?

        blob.purge
      end

      # Bilan d'un import pour l'historique : « Import complet : 1 773 entités, 1 532 relations, 16 fiches personnages »
      def self.summary(stats)
        counts = if stats[:added]
                   ["#{stats[:added][:summaries]} résumé(s)", "#{stats[:added][:character_profiles]} fiche(s) personnage",
                    "#{stats[:added][:narrative_events].to_i} événement(s) ajouté(s)"]
                 else
                   ["#{stats[:entities]} entités", "#{stats[:relations]} relations",
                    "#{stats[:character_profiles]} fiches personnages",
                    ("#{stats[:narrative_events]} événements" if stats[:narrative_events].to_i.positive?)].compact
                 end
        "#{stats[:mode].to_s.upcase_first} : #{counts.join(', ')}"
      end

      private

      def write!(changes)
        blob.update!(metadata: blob.metadata.merge(KEY => info.merge(changes)))
      end
    end
  end
end
