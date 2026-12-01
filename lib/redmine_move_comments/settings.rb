# frozen_string_literal: true

module RedmineMoveComments
  # Zugriff auf die globalen Plugin-Einstellungen (Code-Standard Abschnitt 5). Gespeichert bleibt alles in
  # Setting.plugin_redmine_move_comments; die Schluessel sind Strings und aendern sich nicht.
  # Redmine setzt die Vorgabewerte nur, wenn noch keine Zeile in der Datenbank liegt (Neuinstallation). Ein
  # gespeicherter Hash, dem ein Schluessel fehlt (Bestandsinstallation, ausgeschaltetes Kontrollkaestchen), wird
  # NICHT aus DEFAULTS ergaenzt: ein fehlender Schluessel gilt wie im Altstand (c250e21) als aus.
  module Settings
    DEFAULTS = {
      'show_user_tickets'      => '0',
      'enable_ticket_search'   => '0',
      'show_owned_tickets'     => '0',
      'show_commented_tickets' => '1',
      'show_project_info'      => '0',
      'redirect_after_move'    => '0',
      # Neue Schalter ab 0.4.0: '0' = Verhalten des Altstands (c250e21), '1' = Verhalten der Fehlerkorrekturen (Q05, Q01).
      'suppress_move_notifications' => '0',
      'require_private_note_permission_on_move' => '0'
    }.freeze

    # K3 (Ziehen): Schluessel, der frueher dem Plugin journal_navigator gehoerte. Er steht bewusst NICHT in DEFAULTS:
    # Nur ein nicht gesetzter Schluessel (nil) greift auf den alten Ort zurueck.
    SUBTICKET_MOVE_KEY = 'subticket_move_enabled'
    LEGACY_PLUGIN_ID = :redmine_journal_navigator

    module_function

    # Die gespeicherten Werte ohne Ergaenzung; leer, wenn nichts gespeichert ist oder der Zugriff scheitert.
    def raw
      value = Setting.plugin_redmine_move_comments
      value.respond_to?(:to_h) ? value.to_h : {}
    rescue StandardError
      {}
    end

    # Alle gespeicherten Schluessel, ohne Ergaenzung aus DEFAULTS (fehlend = aus, wie im Altstand).
    # Liefert jedes Mal einen neuen Hash.
    def all
      raw.dup
    end

    # Der gespeicherte Wert eines Schluessels; nil, wenn er fehlt (kein Vorgabewert, siehe oben).
    def [](key)
      RedmineBase::Settings.read(:redmine_move_comments, key.to_s, nil)
    end

    # '1' und 'true' gelten als an, alles andere (auch fehlend) als aus.
    def bool(key)
      truthy?(self[key])
    end

    # K3: Ob das Verschieben per Ziehen in Untertickets an ist (Oberflaeche und Endpunkt).
    # Ist der eigene Schluessel gesetzt (auch '0'), gilt er allein. Ist er nicht gesetzt (nil oder leer), wird der Wert
    # von Setting.plugin_redmine_journal_navigator['subticket_move_enabled'] gelesen (nur lesen, nie schreiben),
    # solange dieses Plugin installiert ist; sonst ist die Funktion aus.
    def subticket_move_enabled?
      own = self[SUBTICKET_MOVE_KEY]
      return truthy?(own) unless own.to_s.strip.empty?

      truthy?(legacy_raw[SUBTICKET_MOVE_KEY])
    end

    # Die gespeicherten Werte des Plugins journal_navigator (alter Ort der Einstellung); leer, wenn das Plugin fehlt
    # oder der Zugriff scheitert. Wird nur gelesen.
    def legacy_raw
      return {} unless RedmineBase::Plugins.available?(LEGACY_PLUGIN_ID)

      value = Setting.plugin_redmine_journal_navigator
      value.respond_to?(:to_h) ? value.to_h : {}
    rescue StandardError
      {}
    end

    def truthy?(value)
      %w[1 true].include?(value.to_s.strip.downcase)
    end
  end
end
