# frozen_string_literal: true

module RedmineMoveComments
  # Anmeldung der Hook-Listener (Code-Standard Abschnitt 2 und 4).
  # Abweichung vom Standard: Die Listener-Klassen heissen MoveCommentsHooks und MoveCommentsViewHooks und liegen
  # unter lib/ statt unter lib/redmine_move_comments/hooks/; die Klasse MoveCommentsHooks ist Vertrag mit den
  # Nachbar-Plugins (mail_handler, comment_pdftopng, sendmail erkennen sie am Namen).
  module Hooks
    # Ein Listener meldet sich beim Laden seiner Klasse bei Redmine an (Redmine::Hook::Listener.inherited).
    # Zeitwerk laedt aber erst beim ersten Zugriff; darum wird jede Listener-Klasse hier beim Start angesprochen.
    def self.register
      [::MoveCommentsHooks, ::MoveCommentsViewHooks, RedmineMoveComments::Hooks::PluginsLoadedHook]
    end
  end
end
