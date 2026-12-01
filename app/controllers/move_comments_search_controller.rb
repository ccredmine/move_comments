# frozen_string_literal: true

# Such-Endpunkte fuer die Ticket-Autovervollstaendigung im Formular "Kommentar verschieben" (Routen in
# config/routes.rb). Beide liefern JSON und nur Tickets, die der angemeldete Benutzer sehen darf (Issue.visible).
#
# Abweichung vom Code-Standard Abschnitt 6: Statt einer deklarierten Berechtigung genuegt die Anmeldung
# (require_login). Die Endpunkte geben nur sichtbare Tickets zurueck; das Recht zum Verschieben (add_issue_notes
# im Zielprojekt) prueft der Hook beim Speichern. Eine eigene Berechtigung waere eine Verhaltensaenderung.
class MoveCommentsSearchController < ApplicationController
  RESULT_LIMIT = 15

  before_action :require_login

  # Trefferliste der Ticketsuche: Nummer (mit oder ohne "#") oder Teil des Betreffs.
  def issues
    term = params[:term].to_s.strip
    return render json: [] if term.blank?

    rows = search_scope(term, params[:project_id]).joins(:project).order(:id).limit(RESULT_LIMIT)
                                                  .pluck(:id, :subject, 'projects.name')
    render json: rows.map { |id, subject, project| { id: id, subject: subject, project: project } }
  end

  # Projekt und Betreff eines Tickets, damit das Formular vor dem Verschieben in ein anderes Projekt warnen kann.
  def check_issue_project
    issue_id = params[:issue_id].to_s.strip
    return render json: { error: 'not_found' }, status: :not_found if issue_id.blank?

    issue = Issue.visible(User.current).find_by(id: issue_id.to_i)
    return render json: { error: 'not_found' }, status: :not_found unless issue

    render json: {
      project_id:   issue.project_id,
      project_name: issue.project.name,
      issue_id:     issue.id,
      subject:      issue.subject
    }
  end

  private

  # Sichtbare Tickets, die zum Suchbegriff passen (optional auf ein Projekt beschraenkt).
  def search_scope(term, project_id)
    query = Issue.visible(User.current)
    query = query.where(project_id: project_id) if project_id.present?

    number = term.delete_prefix('#')
    if number.match?(/^\d+$/)
      query.where(id: number.to_i)
    else
      query.where("LOWER(#{Issue.table_name}.subject) LIKE LOWER(?)", "%#{term}%")
    end
  end
end
