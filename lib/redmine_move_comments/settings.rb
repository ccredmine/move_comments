# frozen_string_literal: true

module RedmineMoveComments
  # Zugriff auf die globalen Plugin-Einstellungen (Code-Standard Abschnitt 5). Gespeichert bleibt alles in
  # Setting.plugin_redmine_move_comments; die Schluessel sind Strings und aendern sich nicht.
  # Redmine setzt die Vorgabewerte nur, wenn noch keine Zeile in der Datenbank liegt; bei Teilwerten
  # ergaenzt `all` die fehlenden Schluessel aus DEFAULTS.
  module Settings
    DEFAULTS = {
      'show_user_tickets'      => '0',
      'enable_ticket_search'   => '0',
      'show_owned_tickets'     => '0',
      'show_commented_tickets' => '1',
      'show_project_info'      => '0',
      'redirect_after_move'    => '0'
    }.freeze

    module_function

    # Die gespeicherten Werte ohne Ergaenzung; leer, wenn nichts gespeichert ist oder der Zugriff scheitert.
    def raw
      value = Setting.plugin_redmine_move_comments
      value.respond_to?(:to_h) ? value.to_h : {}
    rescue StandardError
      {}
    end

    # Alle Schluessel: gespeicherte Werte vor DEFAULTS. Liefert jedes Mal einen neuen Hash.
    def all
      DEFAULTS.merge(raw)
    end

    def [](key)
      all[key.to_s]
    end

    # '1' und 'true' gelten als an, alles andere (auch fehlend) als aus.
    def bool(key)
      %w[1 true].include?(self[key].to_s.strip.downcase)
    end
  end
end
