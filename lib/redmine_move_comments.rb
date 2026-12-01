# frozen_string_literal: true

# Namensraum des Plugins. Alles Weitere laedt Zeitwerk (lib/ und app/* sind im Autoload-Pfad).
module RedmineMoveComments
  # Einzige Quelle der Versionsnummer; init.rb liest sie (Code-Standard Abschnitt 13).
  VERSION = '0.4.0'

  LOG_PREFIX = '[redmine_move_comments]'

  # Laenge, auf die Fehlermeldungen im Log gekuerzt werden.
  LOG_MESSAGE_LIMIT = 200

  # Einziger Weg ins Log (Code-Standard Abschnitt 9): Rails.logger mit einheitlichem Praefix.
  # Keine Kommentartexte, Betreffzeilen oder Adressen uebergeben; Tickets und Kommentare nur ueber ihre Nummer nennen.
  def self.log(level, message)
    Rails.logger&.public_send(level, "#{LOG_PREFIX} #{message}")
  end

  # Fehler fuer das Log: Klasse und gekuerzte Meldung.
  def self.describe_error(error)
    "#{error.class}: #{error.message.to_s.tr("\n", ' ').first(LOG_MESSAGE_LIMIT)}"
  end
end
