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

  test "citation dans une phrase : surlignée dès trois mots, quels que soient les guillemets" do
    html = format_message(%(Il dit : « Je ne me presse jamais » puis repart.))
    assert_includes html, %(<mark class="message-citation">« Je ne me presse jamais »</mark>)
    assert_includes format_message(%(Fogg note “le train part à huit heures”.)), %(<mark class="message-citation">“le train)
    assert_includes format_message(%(Il écrit "tout est prévu ici" sans trembler.)), %(<mark class="message-citation">)
  end

  test "pas de surlignage pour un nom entre guillemets ni dans un extrait déjà présenté" do
    assert_not_includes format_message("Ils embarquent sur le « Mongolia » à Suez."), "<mark"
    html = format_message("> « Phileas Fogg était un homme réglé »")
    assert_not_includes html, "<mark"
    assert_includes html, "message-quote--excerpt"
  end

  test "le HTML reste échappé dans une citation" do
    html = format_message(%(Il dit « <script>alert(1)</script> trois mots ici »))
    assert_not_includes html, "<script>"
  end
end
