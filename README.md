# Redmine Move Comments

Verschiebt einzelne Kommentare (Journals) von einem Ticket in ein anderes. Beim Verschieben wird im Zielticket ein neues Journal angelegt, Anhänge und deren Journal-Details werden umgehängt, anschließend wird das Quell-Journal gelöscht (bzw. nur die Notiz entfernt, falls noch andere Änderungsdetails daran hängen).

## Hooks

Das Plugin ruft keine anderen Plugins auf (zwei lesende Ausnahmen: siehe „Ziehen in Untertickets“). Wer beim Verschieben etwas mitnehmen will, hängt sich an einen der beiden Hooks. Beide bekommen den Kontext `source_journal`, `new_journal` und `target_issue`.

- `:move_comments_before_source_cleanup`: feuert innerhalb der Transaktion, nachdem das neue Journal gespeichert und die Anhänge umgehängt sind, unmittelbar bevor das Quell-Journal aufgeräumt wird. Hier gehören Zeilen hin, die am Quell-Journal hängen und beim Löschen verloren gingen. Ein Fehler im Listener macht das ganze Verschieben rückgängig.
- `:move_comments_after_journal_move`: feuert nach dem Commit der Transaktion.

## Zusammenspiel mit anderen Plugins

- **redmine_sendmail** (neuer Stand): Der Listener `RedmineSendmail::Hooks::MoveHook` hängt die Zeilen aus `RedmineSendmailDispatch` (Versand-Badges) im Hook `:move_comments_before_source_cleanup` auf das neue Journal und Ticket um. Ein älterer sendmail ohne diesen Listener verliert die Zuordnung; move_comments schreibt dann eine Warnung ins Log (`[redmine_move_comments]`).
- **redmine_mail_handler**: Der Listener `MailHandlerHooks` schreibt die Marker-Zeile in `mail_handler_journal_mails` im Hook `:move_comments_after_journal_move` auf das neue Journal und Ticket um. Ohne mail_handler gibt es keinen Marker.
- Ein älterer mail_handler rendert `issues/_mail_handler_info`. Fehlt ihm das Partial, hängt move_comments einen eigenen Kompat-Pfad (`app/views_compat`) an die View-Pfade und schreibt eine Warnung ins Log. Ein neuer oder fehlender mail_handler braucht ihn nicht.

## Ziehen in Untertickets

Auf einer Ticketseite mit sichtbaren Untertickets lässt sich ein Kommentar auf ein Unterticket ziehen (oder dort über eine Auswahl wählen). Die Funktion gehört seit der Konsolidierung K3 zu move_comments und läuft ohne journal_navigator.

- **Einstellung** `subticket_move_enabled` (Administration, Plugin-Einstellungen von move_comments). Ohne eigenen Wert gilt lesend der Wert gleichen Namens aus den Einstellungen von journal_navigator; ist beides nicht gesetzt, ist die Funktion aus. Zentral: `RedmineMoveComments::Settings.subticket_move_enabled?`.
- **Endpunkt** `POST /journal_navigator/move_comment` (Parameter `journal_id`, `target_issue_id`; Antwort JSON `{ok, journal_id, target_issue_id}` oder `{ok: false, error}`). Der Pfad bleibt aus Gründen der Kompatibilität bestehen. Bedient wird er vom `MoveCommentsDragController` (Routenname `move_comments_drag_move_comment`).
- **Oberfläche** `assets/javascripts/move_comments_drag.js` mit `window.RedmineCommentMove.apply(opts)`; die Konfiguration (Route, Beschriftungen, Ziele) steht als JSON im Datenattribut `data-mc-drag-config` des Elements `#mc-drag-config`. Bei aktivem Modus trägt `body` die Klasse `jn-move-active`.
- **Alter journal_navigator**: Bringt er noch eigene Oberfläche (`assets/javascripts/comment_move.js`) mit, zeigt move_comments keine zweite und schreibt eine Warnung ins Log. Ein älterer journal_navigator bedient den Pfad weiter selbst (seine Route gewinnt).
