# Charge config/roman_ai.yml (configuration IA unique) dans Rails.configuration.x.roman_ai.
# Conversion récursive en ActiveSupport::OrderedOptions : accès lisible RomanAi.config.embeddings.model
to_options = lambda do |value|
  next value unless value.is_a?(Hash)

  value.each_with_object(ActiveSupport::OrderedOptions.new) { |(key, item), options| options[key] = to_options.call(item) }
end
Rails.configuration.x.roman_ai = to_options.call(Rails.application.config_for(:roman_ai))
