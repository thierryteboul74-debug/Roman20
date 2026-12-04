require "test_helper"

class MessagesHelperTest < ActionView::TestCase
  test "les repères de sources du contexte RAG ne sont pas montrés au lecteur" do
    text = "**Passepartout est le domestique de Fogg** [S1].\n\nIl part de Londres [S2, F1] (voir [C12]) puis [R][T]."
    assert_equal "**Passepartout est le domestique de Fogg**.\n\nIl part de Londres puis.", reader_text(text)
  end

  test "un texte sans repère est inchangé" do
    text = "Chapitre III — Fogg [et] Passepartout (à Suez)"
    assert_equal text, reader_text(text)
  end
end
