# frozen_string_literal: true

require 'redmine'

# Namensraum und VERSION. Alles Weitere laedt Zeitwerk (lib/ und app/* sind im Autoload-Pfad).
require_relative 'lib/redmine_move_comments'

# init.rb laeuft bereits innerhalb von to_prepare (Code-Standard Abschnitt 3.2); die Aufrufe sind idempotent.
# Patch auf Journal per prepend; Hook-Listener anmelden. Die Routen stehen in config/routes.rb.
# Vor dem register-Block steht nichts, was Konstanten der Basis braucht: Fehlt ccredmine_base, bricht der Start mit
# Redmine::PluginRequirementError ab und nicht mit NameError (Basis-Anschluss, 0.5.0).
RedmineMoveComments::Patches.apply
RedmineMoveComments::Hooks.register

Redmine::Plugin.register :redmine_move_comments do
  requires_redmine_plugin :ccredmine_base, version_or_higher: '1.0.0'
  name 'Redmine Move Comments plugin'
  author 'Leander Kretschmer'
  author_url 'https://github.com/leanderkretschmer'
  description 'Redmine move comments plugin'
  version RedmineMoveComments::VERSION
  url 'https://github.com/ccredmine/move_comments'
  requires_redmine version_or_higher: '6.0.0'

  settings default: RedmineMoveComments::Settings::DEFAULTS.dup,
           partial: 'settings/move_comments_settings'
end
