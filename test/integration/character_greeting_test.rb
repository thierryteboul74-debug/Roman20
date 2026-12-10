require "test_helper"

# « Parler avec… » un personnage pour la première fois : il écrit, puis se présente.
class CharacterGreetingTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(email: "greeting-#{SecureRandom.hex(3)}@example.com", password: "password123")
    sign_in @user
    @graph, @data = finalized_graph!
    @graph.activate!
    @book = @graph.book
    @user.users_books.create!(book: @book)
  end

  test "première conversation avec un personnage : son mot de bienvenue, animé « est en train d'écrire »" do
    assert_difference -> { Message.count }, 1 do
      post book_chats_path(@book), params: { entity_id: @data[:passepartout].id }
    end
    chat = @user.chats.order(:id).last
    greeting = chat.messages.sole
    assert_equal "assistant", greeting.role
    assert_equal "Bonjour ! Tu veux me poser une question ?", greeting.content
    assert_equal ["character", "Passepartout", true], greeting.persona.values_at("kind", "label", "greeting")

    follow_redirect!
    assert_select "#message_#{greeting.id}.message--greeting-live" do
      assert_select ".message__typing", text: /Passepartout est en train d'écrire…/
      assert_select ".message__body", text: /Bonjour ! Tu veux me poser une question ?/
    end
  end

  test "plus tard : le mot de bienvenue s'affiche sans animation" do
    post book_chats_path(@book), params: { entity_id: @data[:passepartout].id }
    chat = @user.chats.order(:id).last
    greeting = chat.messages.sole
    greeting.update_columns(created_at: 1.minute.ago)

    get book_chat_path(@book, chat)
    assert_select "#message_#{greeting.id}.message--greeting-live", 0
    assert_select ".message__typing", 0
    assert_select "#message_#{greeting.id} .message__body", text: /Bonjour ! Tu veux me poser une question ?/
  end

  test "déjà parlé avec ce personnage : pas de nouveau mot de bienvenue" do
    post book_chats_path(@book), params: { entity_id: @data[:passepartout].id }
    chat = @user.chats.order(:id).last

    assert_no_difference -> { Message.count } do
      post book_chats_path(@book), params: { entity_id: @data[:passepartout].id }
    end
    assert_redirected_to book_chat_path(@book, chat)
  end
end
