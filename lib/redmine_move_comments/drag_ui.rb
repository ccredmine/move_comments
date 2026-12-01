# frozen_string_literal: true

module RedmineMoveComments
  # K3: Schutz gegen doppelte Oberflaeche. Das alte journal_navigator bringt eine eigene Drag-Oberflaeche mit
  # (assets/javascripts/comment_move.js) und ruft dieselben Klassen und Funktionen auf. Ist sie vorhanden, zeigt
  # move_comments keine eigene (sonst gaebe es zwei Griffe und zwei Schalter je Kommentar). Sobald journal_navigator
  # die Datei entfernt hat, uebernimmt move_comments die Oberflaeche ohne weitere Einstellung.
  module DragUi
    LEGACY_PLUGIN_ID = :redmine_journal_navigator
    LEGACY_SCRIPT = 'assets/javascripts/comment_move.js'

    module_function

    # Ob die alte Oberflaeche von journal_navigator vorhanden ist (Plugin installiert und Skript im Plugin-Verzeichnis).
    def legacy_ui?
      return false unless Redmine::Plugin.installed?(LEGACY_PLUGIN_ID)

      File.file?(File.join(Redmine::Plugin.find(LEGACY_PLUGIN_ID).directory.to_s, LEGACY_SCRIPT))
    rescue StandardError
      false
    end

    # Schreibt beim Start eine Warnung ins Log, wenn die alte Oberflaeche vorhanden ist. Gibt zurueck, ob gewarnt wurde.
    def warn_if_legacy
      return false unless legacy_ui?

      RedmineMoveComments.log(
        :warn,
        "journal_navigator bringt noch eigene Drag-Oberflaeche mit (#{LEGACY_SCRIPT}); " \
        'move_comments zeigt dann keine eigene an. Ein aktuelles journal_navigator ohne diese Datei ' \
        'ueberlaesst sie move_comments.'
      )
      true
    end
  end
end
