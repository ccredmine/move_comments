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
# K3: Verschieben per Ziehen in ein Unterticket (Vertrag 6). Der Pfad stammt aus journal_navigator und bleibt
# gleich, damit die Oberflaeche und Aufrufer nichts aendern muessen. Ist das alte journal_navigator mit seiner
# eigenen Route noch installiert, steht dessen Route in der Routentabelle zuerst (Plugins laden alphabetisch) und
# gewinnt; diese Route ist dann nur ein ungenutzter Zwilling (siehe Mischbetrieb im Aenderungsbericht).
post 'journal_navigator/move_comment',
     to: 'move_comments_drag#move_comment',
     as: 'move_comments_drag_move_comment'
