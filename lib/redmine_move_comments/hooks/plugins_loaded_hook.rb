# frozen_string_literal: true

module RedmineMoveComments
  module Hooks
    # Redmine ruft after_plugins_loaded nach den init.rb aller Plugins auf (plugin_loader.rb:60-64). Erst dann
    # steht fest, ob und in welchem Stand redmine_mail_handler installiert ist (K5a, MailHandlerCompat).
    class PluginsLoadedHook < Redmine::Hook::Listener
      def after_plugins_loaded(_context = {})
        RedmineMoveComments::MailHandlerCompat.apply
        # K3: Warnung, wenn das alte journal_navigator noch eine eigene Drag-Oberflaeche mitbringt.
        RedmineMoveComments::DragUi.warn_if_legacy
      rescue StandardError => e
        RedmineMoveComments.log(:error, "compatibility partial not set up: #{RedmineMoveComments.describe_error(e)}")
      end
    end
  end
end
