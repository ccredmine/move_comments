# frozen_string_literal: true

# Konsolidierung K3: Verschieben eines Kommentars in ein Unterticket per Ziehen oder Auswahlliste. Der Endpunkt
# (POST /journal_navigator/move_comment, Vertrag 6) gehoerte frueher dem Plugin journal_navigator; die Route
# steht jetzt in config/routes.rb dieses Plugins. Antworten, Statuscodes und JSON entsprechen dem alten
# Controller, damit die bestehende Oberflaeche unveraendert weiterarbeitet.
#
# Das Umhaengen selbst macht der Hook :controller_journals_edit_post (MoveCommentsHooks), derselbe Weg wie beim
# Bearbeiten-Formular.
#
# Abweichung vom Code-Standard Abschnitt 10 (auf Wunsch des Auftrags K3): Bei einem unerwarteten Fehler steht die
# Fehlermeldung im JSON ("Fehler beim Verschieben: ..."), weil die bestehende Oberflaeche sie anzeigt.
class MoveCommentsDragController < ApplicationController
  before_action :require_login

  # Zweige und Statuscodes (in dieser Reihenfolge):
  #   Funktion aus 403 | Kommentar fehlt 404 | kein Ticket-Kommentar 422 | keine Berechtigung 403 |
  #   Zielticket fehlt 404 | Ziel kein Unterticket 422 | Hook lehnt das Ziel ab 422 | Fehler 500 | sonst 200.
  def move_comment
    return render_json_error(l(:text_mc_drag_disabled), :forbidden) unless RedmineMoveComments::Settings.subticket_move_enabled?

    journal = Journal.find_by(id: params[:journal_id])
    return render_json_error(l(:text_mc_drag_comment_not_found), :not_found) unless journal
    return render_json_error(l(:text_mc_drag_not_an_issue_comment), :unprocessable_entity) unless journal.journalized_type == 'Issue'

    source_issue = journal.journalized
    return render_json_error(l(:text_mc_drag_no_permission), :forbidden) unless source_issue&.visible? && journal.editable_by?(User.current)

    target_issue = Issue.visible.find_by(id: params[:target_issue_id])
    return render_json_error(l(:text_mc_drag_target_not_found), :not_found) unless target_issue
    unless source_issue.descendants.visible.exists?(id: target_issue.id)
      return render_json_error(l(:text_mc_drag_target_not_a_subticket), :unprocessable_entity)
    end

    call_move_hook(journal, source_issue, target_issue)

    if journal.respond_to?(:wrong_new_issue_id) && journal.wrong_new_issue_id.present?
      return render_json_error(l(:text_mc_drag_target_rejected, id: target_issue.id), :unprocessable_entity)
    end

    render json: { ok: true, journal_id: journal.id, target_issue_id: target_issue.id }
  rescue StandardError => e
    RedmineMoveComments.log(:error, "Ziehen fehlgeschlagen: #{RedmineMoveComments.describe_error(e)}")
    render_json_error(l(:text_mc_drag_move_failed, message: e.message), :internal_server_error)
  end

  private

  def call_move_hook(journal, source_issue, target_issue)
    Redmine::Hook.call_hook(
      :controller_journals_edit_post,
      controller: self,
      request:    request,
      project:    source_issue.project,
      journal:    journal,
      params:     { 'new_issue_id' => target_issue.id.to_s }
    )
  end

  # Heisst bewusst nicht render_error: Das ist ein Kernverfahren von ApplicationController (Aufruf mit einem Hash, z. B. in
  # handle_unverified_request bei ungueltigem CSRF-Token); ein gleichnamiges Verfahren mit anderer Signatur liesse jene
  # Antwort mit 500 scheitern (so im alten journal_navigator, JN-F79).
  def render_json_error(message, status)
    render json: { ok: false, error: message }, status: status
  end
end
