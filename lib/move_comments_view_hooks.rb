# frozen_string_literal: true

# Bindet Stil und Skript des Plugins (assets/) auf den Ticketseiten ein (Q12). Das Bearbeitungsformular eines
# Kommentars wird per AJAX (journals/edit.js) in die Ticketseite eingefuegt; ein Skript im Partial wuerde bei jedem
# Oeffnen neu ausgeliefert und liefe nicht unter strenger Content-Security-Policy. Das Skript arbeitet mit
# Ereignis-Delegation am document und braucht deshalb nur einmal geladen zu werden.
#
# K3 (Ziehen): Auf der Ticketseite (issues#show) kommen, nur wenn die Funktion an ist, der Benutzer angemeldet ist,
# das Ticket sichtbare Untertickets hat und das alte journal_navigator keine eigene Oberflaeche mitbringt, noch
# das Stylesheet (Kopf) sowie ein Datenelement mit der Konfiguration und zwei Skripte (Seitenende) hinzu.
#
# Getrennt von MoveCommentsHooks (Vertrag mit den Nachbar-Plugins: Klasse und Hook-Namen bleiben unveraendert).
class MoveCommentsViewHooks < Redmine::Hook::ViewListener
  PLUGIN = 'redmine_move_comments'
  CONFIG_ID = 'mc-drag-config'

  # @param context [Hash] Hook-Kontext mit :controller
  # @return [String] Link- und Script-Tags oder '' ausserhalb der Ticketseiten
  def view_layouts_base_html_head(context = {})
    return '' unless context[:controller].is_a?(IssuesController)

    tags = stylesheet_link_tag('move_comments', plugin: PLUGIN) + javascript_include_tag('move_comments', plugin: PLUGIN)
    # media: 'all', weil Rails sonst media="screen" setzt und die Druckregeln (@media print) nie griffen (JN-F83)
    tags += stylesheet_link_tag('move_comments_drag', plugin: PLUGIN, media: 'all') if drag_config(context[:controller])
    tags
  rescue StandardError => e
    # Ein Fehler hier darf die Seite nicht zerstoeren (Code-Standard Abschnitt 10)
    RedmineMoveComments.log(:error, "head tags not rendered: #{RedmineMoveComments.describe_error(e)}")
    ''
  end

  # K3: Konfiguration der Verschiebe-Oberflaeche als Datenattribut (kein Inline-Skript) und die beiden Skripte.
  #
  # @param context [Hash] Hook-Kontext mit :controller
  # @return [String] Element und Script-Tags, '' wo keine Oberflaeche erscheint
  def view_layouts_base_body_bottom(context = {})
    config = drag_config(context[:controller])
    return '' unless config

    content_tag(:div, '', id: CONFIG_ID, hidden: true, data: { mc_drag_config: config.to_json }) +
      javascript_include_tag('move_comments_drag', 'move_comments_drag_boot', plugin: PLUGIN)
  rescue StandardError => e
    RedmineMoveComments.log(:error, "drag interface not rendered: #{RedmineMoveComments.describe_error(e)}")
    ''
  end

  private

  # Die Konfiguration fuer diese Anfrage; einmal je Anfrage berechnet (Kopf und Seitenende brauchen sie beide).
  def drag_config(controller)
    return nil unless controller.is_a?(IssuesController) && controller.action_name == 'show'
    return controller.instance_variable_get(:@mc_drag_config) if controller.instance_variable_defined?(:@mc_drag_config)

    controller.instance_variable_set(
      :@mc_drag_config,
      RedmineMoveComments::DragConfig.build(controller.instance_variable_get(:@issue), User.current,
                                            controller.move_comments_drag_move_comment_path)
    )
  end
end
