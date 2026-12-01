# frozen_string_literal: true

module RedmineMoveComments
  # K5a: Das Partial issues/_mail_handler_info gehoert jetzt dem Plugin redmine_mail_handler. Der ALTE
  # mail_handler (Stand A) bringt es nicht mit und rendert es im Hook view_issues_show_description_bottom; ohne
  # die Datei antworten alle Ticketseiten mit 404. Damit ein Mischbetrieb (neues move_comments, alter
  # mail_handler) nicht daran scheitert, haengt diese Klasse den Ordner app/views_compat an die Ansichtspfade,
  # aber nur dann, wenn redmine_mail_handler installiert ist und das Partial NICHT selbst mitbringt.
  # Ohne mail_handler und mit dem neuen mail_handler bleibt der Pfad unberuehrt.
  #
  # ENTFAELLT zusammen mit app/views_compat, sobald der alte mail_handler nirgends mehr laeuft.
  module MailHandlerCompat
    PLUGIN_ID = :redmine_mail_handler
    PARTIAL_PATH = 'app/views/issues/_mail_handler_info.html.erb'
    VIEW_PATH = File.expand_path('../../app/views_compat', __dir__)

    # Haengt den Kompatibilitaetspfad an, wenn er gebraucht wird. Idempotent (Code-Reload).
    #
    # @return [Boolean] true, wenn der Kompatibilitaetspfad danach aktiv ist
    def self.apply
      return false unless needed?

      unless active?
        ActionController::Base.append_view_path(VIEW_PATH)
        RedmineMoveComments.log(
          :warn,
          "redmine_mail_handler without its own #{PARTIAL_PATH} found (old version): compatibility partial " \
          "from #{File.basename(VIEW_PATH)} is used. Update redmine_mail_handler; the compatibility path then becomes obsolete"
        )
      end
      true
    end

    # @return [Boolean] true, wenn mail_handler installiert ist und das Partial nicht selbst mitbringt
    def self.needed?
      plugin = Redmine::Plugin.find(PLUGIN_ID)
      !File.exist?(File.join(plugin.directory.to_s, PARTIAL_PATH))
    rescue Redmine::PluginNotFound
      false
    end

    # @return [Boolean] ob der Kompatibilitaetspfad in den Ansichtspfaden steht
    def self.active?
      ActionController::Base.view_paths.paths.map(&:to_s).include?(VIEW_PATH)
    end
  end
end
