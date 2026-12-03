# Aides d'affichage pour la colonne « Mes conversations » de la page du chat
module ChatsHelper
  PERIODS = ["Aujourd'hui", "Cette semaine", "Plus ancien"].freeze

  # Regroupe les conversations par période d'activité, dans l'ordre Aujourd'hui → Plus ancien
  def chats_by_period(chats)
    groups = chats.group_by { |chat| chat_period(chat) }
    PERIODS.filter_map { |period| [period, groups[period]] if groups[period] }
  end

  def chat_period(chat)
    if chat.updated_at.to_date == Date.current
      "Aujourd'hui"
    elsif chat.updated_at >= 7.days.ago
      "Cette semaine"
    else
      "Plus ancien"
    end
  end

  # Aperçu : la dernière question posée dans la conversation
  def chat_preview(chat)
    chat.messages.where(role: "user").order(:id).last&.content.to_s.truncate(60)
  end

  def sidebar_title(chat)
    chat.untitled? ? Chat::DEFAULT_TITLE : chat.title
  end
end
