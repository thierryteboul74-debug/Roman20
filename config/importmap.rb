# Pin npm packages by running ./bin/importmap

pin "application"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
pin "bootstrap", to: "bootstrap.min.js", preload: true
pin "@popperjs/core", to: "popper.js", preload: true
# Graphe des personnages : chargé seulement par graph_controller.js (preload: false)
pin "d3-force", preload: false # @3.0.0
pin "d3-dispatch", preload: false # @3.0.2
pin "d3-quadtree", preload: false # @3.0.2
pin "d3-timer", preload: false # @3.0.2
pin "confirm_dialog" # confirmations dans une fenêtre de l'application (Turbo.config.forms.confirm)
pin "driver.js" # @1.14.0
