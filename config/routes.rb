# frozen_string_literal: true

# Such-Endpunkte fuer die Ticket-Autovervollstaendigung (F10 bis F16) und die Projektpruefung vor dem
# Verschieben (F15, F16). Redmine laedt diese Datei innerhalb seines eigenen Routen-Aufbaus
# (config/routes.rb des Kerns); deshalb hier kein eigenes `RedmineApp::Application.routes.draw`:
# ein verschachteltes `draw` wuerde die Routentabelle leeren (Q10, Q24).
get 'move_comments_search/issues',
    to: 'move_comments_search#issues',
    as: 'move_comments_search_issues'
get 'move_comments_search/check_issue_project',
    to: 'move_comments_search#check_issue_project',
    as: 'move_comments_search_check_issue_project'
