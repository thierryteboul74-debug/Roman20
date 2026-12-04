# Sécurité des tests : AUCUN appel IA réel n'est possible pendant la suite (le client RubyLLM lève).
Roman::Ai::RubyLlmClient.prepend(Module.new do
  def embed(*) = raise("appel IA réel interdit pendant les tests")
  def complete_json(**) = raise("appel IA réel interdit pendant les tests")
end)

# Outils communs aux tests du parcours 4.4 : faux client IA, prédicats du référentiel, mini-PDF.
module RomanAiTestHelper
  PAGE = Array.new(40) { |i| "Phileas Fogg et Passepartout quittèrent Londres pour Suez, étape #{i}. Fix les suivait." }

  def install_fake_ai!(**options)
    @fake_ai = FakeAiClient.new(**options)
    Roman::Ai.client = @fake_ai
    Roman::Ai.chat_responder = FAKE_CHAT_RESPONDER
    FAKE_CHAT_RESPONDER_CALLS.clear
    @fake_ai
  end

  def uninstall_fake_ai!
    Roman::Ai.client = FakeAiClient.new # jamais nil : le client réel est de toute façon bloqué
    Roman::Ai.chat_responder = FAKE_CHAT_RESPONDER
  end

  def seed_predicates!
    YAML.load_file(Rails.root.join("db/seeds/predicates.yml")).each do |attrs|
      Predicate.find_or_initialize_by(code: attrs["code"])
               .update!(attrs.slice("label", "category", "is_symmetric", "description").merge("active" => true))
    end
  end

  # PDF de 3 pages, 2 chapitres (« I » et « II »), mêmes personnages que le roman pilote.
  def tiny_pdf_path
    @tiny_pdf_path ||= TinyPdf.write(Rails.root.join("tmp/roman_test_#{SecureRandom.hex(4)}.pdf").to_s,
                                     [["I", "DANS LEQUEL PHILEAS FOGG ET PASSEPARTOUT S’ACCEPTENT", "", *PAGE],
                                      PAGE + ["Mr. Fogg arriva enfin à Suez."],
                                      ["II", "OÙ PASSEPARTOUT EST CONVAINCU", "", *PAGE]])
  end

  def remove_tiny_pdf!
    File.delete(@tiny_pdf_path) if @tiny_pdf_path && File.exist?(@tiny_pdf_path)
  end
end

ActiveSupport.on_load(:active_support_test_case) do
  include RomanAiTestHelper
  setup do
    install_fake_ai!
    seed_predicates!
  end
  teardown { remove_tiny_pdf! }
end
