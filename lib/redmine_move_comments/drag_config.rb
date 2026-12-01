# frozen_string_literal: true

module RedmineMoveComments
  # K3: Konfiguration der Verschiebe-Oberflaeche auf der Ticketseite. Wird in MoveCommentsViewHooks gebaut und als
  # Datenattribut ausgeliefert (kein Inline-Skript mit Werten). Das Skript move_comments_drag_boot.js reicht sie an
  # window.RedmineCommentMove.apply weiter.
  module DragConfig
    # Schluessel der Beschriftungen im Skript (apply) und ihr Locale-Schluessel.
    I18N_KEYS = {
      dragHint:     :text_mc_drag_handle_hint,
      confirmMove:  :text_mc_drag_confirm,
      moveError:    :text_mc_drag_error,
      modeOn:       :button_mc_drag_mode_on,
      modeOff:      :button_mc_drag_mode_off,
      modeHint:     :text_mc_drag_mode_hint,
      dockTitle:    :text_mc_drag_dock_title,
      dockRelease:  :text_mc_drag_dock_release,
      pickerTitle:  :text_mc_drag_picker_title,
      pickerFilter: :text_mc_drag_picker_filter,
      pickerEmpty:  :text_mc_drag_picker_empty,
      pickerLast:   :text_mc_drag_picker_last
    }.freeze

    module_function

    # Ob die Oberflaeche auf dieser Ticketseite gezeigt wird: Funktion an, Benutzer angemeldet, keine alte
    # Oberflaeche von journal_navigator, und das Ticket hat fuer den Benutzer sichtbare Untertickets.
    def active?(issue, user = User.current)
      return false unless issue.respond_to?(:descendants) && issue.persisted?
      return false unless user&.logged?
      return false unless RedmineMoveComments::Settings.subticket_move_enabled?
      return false if RedmineMoveComments::DragUi.legacy_ui?

      issue.descendants.visible(user).exists?
    end

    # Ziele (sichtbare Untertickets in Baumreihenfolge) als [{id:, label:}]; label wie in der Ticketliste.
    def targets(issue, user = User.current)
      issue.descendants.visible(user).includes(:tracker).map do |sub|
        { id: sub.id, label: "#{sub.tracker.name} ##{sub.id}: #{sub.subject}" }
      end
    end

    def i18n
      I18N_KEYS.transform_values { |key| ::I18n.t(key) }
    end

    # Die Konfiguration oder nil, wenn auf dieser Seite keine Oberflaeche erscheint.
    # move_url ist die Adresse des Endpunkts (Pfad /journal_navigator/move_comment) samt Unterverzeichnis-Praefix
    # der Installation; der Aufrufer bildet sie mit dem Routenhelfer des Controllers.
    def build(issue, user, move_url)
      return nil unless active?(issue, user)

      { enabled: true, moveUrl: move_url, targets: targets(issue, user), i18n: i18n }
    end
  end
end
