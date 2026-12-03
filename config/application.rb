require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Roman20
  class Application < Rails::Application
    config.generators do |generate|
      generate.assets false
      generate.helper false
      generate.test_framework :test_unit, fixture: false
    end
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    # roman_pipeline : code d'ingestion PDF repris du laboratoire, chargé par require (pas par Zeitwerk)
    config.autoload_lib(ignore: %w[assets tasks roman_pipeline])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Roman 2.0 : schéma au format SQL (db/structure.sql). C'est le seul format qui conserve les
    # extensions (vector, unaccent), la configuration de recherche french_unaccent, les colonnes
    # générées et les triggers d'immutabilité du pipeline. db/schema.rb n'est plus utilisé.
    config.active_record.schema_format = :sql
    # Dump complet : le filtre --schema=public omettrait les CREATE EXTENSION.
    config.active_record.dump_schemas = :all
  end
end
