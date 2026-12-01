# frozen_string_literal: true

# Bindet Stil und Skript des Plugins (assets/) auf den Ticketseiten ein (Q12). Das Bearbeitungsformular eines
# Kommentars wird per AJAX (journals/edit.js) in die Ticketseite eingefuegt; ein Skript im Partial wuerde bei jedem
# Oeffnen neu ausgeliefert und liefe nicht unter strenger Content-Security-Policy. Das Skript arbeitet mit
# Ereignis-Delegation am document und braucht deshalb nur einmal geladen zu werden.
#
# Getrennt von MoveCommentsHooks (Vertrag mit den Nachbar-Plugins: Klasse und Hook-Namen bleiben unveraendert).
class MoveCommentsViewHooks < Redmine::Hook::ViewListener
  PLUGIN = 'redmine_move_comments'

  # @param context [Hash] Hook-Kontext mit :controller
  # @return [String] Link- und Script-Tags oder '' ausserhalb der Ticketseiten
  def view_layouts_base_html_head(context = {})
    return '' unless context[:controller].is_a?(IssuesController)

    stylesheet_link_tag('move_comments', plugin: PLUGIN) +
      javascript_include_tag('move_comments', plugin: PLUGIN)
  rescue StandardError => e
    # Ein Fehler hier darf die Seite nicht zerstoeren (Code-Standard Abschnitt 10)
    RedmineMoveComments.log(:error, "head tags not rendered: #{RedmineMoveComments.describe_error(e)}")
    ''
  end
end
