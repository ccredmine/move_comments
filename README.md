# Redmine Move Comments

Verschiebt einzelne Kommentare (Journals) von einem Ticket in ein anderes. Das Ziel wählt man beim Bearbeiten des Kommentars (Ticketnummer, Suche oder Liste eigener Tickets) oder zieht den Kommentar auf ein Unterticket. Im Zielticket entsteht ein neuer Kommentar; Anhänge ziehen mit, der ursprüngliche Kommentar entfällt.

Plugin-ID: `redmine_move_comments` · Version: siehe `lib/redmine_move_comments.rb` (`VERSION`) · Änderungen: `update-change.md`

## Voraussetzungen

- Redmine 6.0.0 oder höher (getestet mit 6.1.x), Ruby 3.4, MariaDB.
- Das Basis-Plugin `ccredmine_base` (Version 1.0.0 oder höher) ist Pflicht, siehe Abschnitt „Abhängigkeiten“. Das Plugin hat keine eigenen Gems und keine Tabellen.
- Optional: `redmine_sendmail` (neuer Stand mit `RedmineSendmail::Hooks::MoveHook`). Er hängt die Zeilen des Versandprotokolls beim Verschieben um. Ein älterer sendmail verliert sie; `redmine_move_comments` schreibt dann eine Warnung ins Log (siehe Mischbetrieb).
- Optional: `redmine_mail_handler`. Er hängt die Marker-Zeile „kam per E-Mail“ um und ruft das Verschieben in seiner Verteiler-Ansicht und in den Automatismen auf. Ein älterer mail_handler ohne das Partial `issues/_mail_handler_info` wird über einen Kompat-Pfad bedient.
- Optional: `redmine_journal_navigator`. Er ist nicht nötig; sein Wert der Einstellung `subticket_move_enabled` dient nur als Rückfall (siehe Einstellungen).

## Abhängigkeiten

- **`ccredmine_base` (Pflicht, ab Version 0.5.0):** Die Basis muss installiert sein, bevor dieses Plugin installiert wird. Fehlt sie, startet Redmine nicht: `init.rb` verlangt sie als erste Zeile des Registrierblocks (`requires_redmine_plugin :ccredmine_base, version_or_higher: '1.0.0'`), Redmine bricht mit `Redmine::PluginRequirementError` ab und nennt `ccredmine_base`. Die Basis liefert Log, Einstellungs-Leser, Zugriffsprüfung, Verfügbarkeitsprüfung, sichere Hook-Listener, `tokens.css` und `rb_request.js` (CSRF-Token).
- Die Plugin-ID der Basis sortiert vor allen `redmine_*`-Verzeichnissen; Redmine lädt sie deshalb zuerst.
- Optionale Nachbarn stehen unter Voraussetzungen.

## Installation

1. Das Plugin-Verzeichnis muss `redmine_move_comments` heißen (Redmine verlangt Verzeichnis = Plugin-ID), auch wenn das Repository anders heißt:
   `plugins/redmine_move_comments/`
2. Eine Migration gibt es nicht.
3. Redmine neu starten.
4. Administration → Plugins → Redmine Move Comments plugin → Konfigurieren: gewünschte Funktionen einschalten (siehe Einstellungen).

Reihenfolge beim Ausrollen der Plugin-Kette: zuerst `ccredmine_base`, dann `redmine_mail_handler`, dann `redmine_sendmail`, dann `redmine_move_comments`, zuletzt `redmine_journal_navigator`.

## Rücknahme

Verzeichnis `plugins/redmine_move_comments` entfernen und Redmine neu starten. Die Basis `ccredmine_base` kann stehen bleiben; sie hängt nicht von diesem Plugin ab. Das Plugin legt keine Tabellen an; seine Einstellungen (`Setting.plugin_redmine_move_comments`) bleiben in der Tabelle `settings` stehen und schaden nicht.

## Funktionen

- **Kommentar in anderes Ticket verschieben:** Beim Bearbeiten eines Kommentars steht unter dem Notizfeld „Kommentar zu anderem Ticket verschieben“ mit einem Feld für die Ziel-Ticketnummer. Beim Speichern entsteht im Zielticket ein neuer Kommentar mit dem Text des Originals und dem Originalautor. Anhänge des Quelltickets und deren Journal-Details werden umgehängt. Hängen am Quell-Kommentar noch andere Änderungsdetails, bleibt er ohne Notiz bestehen, sonst wird er gelöscht. Alles läuft in einer Transaktion (alles oder nichts). Es gibt keinen Vermerk „verschoben von …“ im Verlauf. Das Zielticket bekommt ein neues `updated_on`, der Verschiebende steht als `updated_by` am neuen Kommentar, das Log führt eine Zeile mit den Nummern (kein Text). Beim Verschieben gilt der neue Kommentar für den Kern als neuer Kommentar im Zielticket: Beobachter, Zugewiesene und Erwähnte werden nach den Kern-Einstellungen benachrichtigt (Verhalten wie bisher). Mit `suppress_move_notifications` entfällt diese Benachrichtigung.
- **Ticketliste:** Mit `show_user_tickets` bietet das Formular eine Liste „Ihre Tickets mit Kommentaren“ an: Tickets des Kommentarautors, in denen er kommentiert hat (`show_commented_tickets`) oder die ihm zugewiesen sind (`show_owned_tickets`), im selben Projekt, höchstens 15, nur für den angemeldeten Benutzer sichtbare Tickets und ohne das Ursprungsticket. Ein Klick übernimmt die Nummer.
- **Ticketsuche:** Mit `enable_ticket_search` sucht ein Suchfeld nach Ticketnummer (mit oder ohne `#`) oder Teil des Betreffs (höchstens 15 sichtbare Treffer, Pfeiltasten, Enter, Escape). Die Tickets sind für den Benutzer sichtbar; die Treffer zeigen Nummer, Betreff und Projekt.
- **Projektwarnung:** Liegt das Zielticket in einem anderen Projekt, erscheint vor dem Speichern ein Dialog „Anderes Projekt“ mit Projekt und Betreff des Ziels. Erst „Trotzdem verschieben“ bestätigt; „Abbrechen“ lässt alles unverändert.
- **Weiterleitung nach dem Verschieben:** Mit `redirect_after_move` wechselt der Browser nach erfolgreichem Verschieben ins Zielticket.
- **Ziehen in Untertickets:** Auf einer Ticketseite mit sichtbaren Untertickets lässt sich ein Kommentar auf ein Unterticket ziehen oder dort über eine Auswahl wählen (Umschalter, Griffe, Dock mit Zielliste). Nur angemeldete Benutzer sehen die Oberfläche; Ziel sind Nachkommen des Tickets, die der Benutzer sehen darf. Es braucht kein journal_navigator. Näheres im Abschnitt „Ziehen in Untertickets“.
- **Hinweise bei Fehlern:** Ist das Ziel unbekannt, unsichtbar, nicht kommentierbar, gleich dem Quellticket oder wird der neue Kommentar nicht gespeichert, bleibt alles unverändert, und im Kommentar steht ein Hinweis („Falsche Ziel-Ticket-ID …“).
- **Sprachen:** Deutsch, Englisch, Spanisch und Französisch (die beiden letzten ohne Prüfung durch Muttersprachler).

## Berechtigungen

Das Plugin deklariert keine eigene Berechtigung und kein Projektmodul. Es gilt:

| Recht | Wirkung |
|---|---|
| Kommentar bearbeiten (Kern: `edit_issue_notes` bzw. `edit_own_issue_notes`) | Das Formular erscheint im Bearbeiten-Dialog des Kommentars; das Verschieben läuft über das Speichern des Kerns. |
| `add_issue_notes` im Zielprojekt | Erforderlich, damit das Ziel zulässig ist (Q01). |
| `set_notes_private` im Zielprojekt | Nur mit der Einstellung `require_private_note_permission_on_move` zusätzlich erforderlich, wenn der verschobene Kommentar privat ist; ohne sie bleibt der Kommentar privat und es genügt das Recht zum Kommentieren. |
| Sichtbarkeit des Zieltickets (`Issue.visible`) | Erforderlich. Ein unsichtbares Ziel wirkt wie ein unbekanntes (die Existenz fremder Tickets wird nicht verraten). |

Die Prüfung gilt für jede Anfrage eines Benutzers (Bearbeiten-Formular, Ziehen). Systemaufrufe ohne `controller` und `request` im Kontext, etwa die Automatik des mail_handler, werden nicht geprüft. Die Such-Endpunkte verlangen nur die Anmeldung (`require_login`) und liefern ausschließlich sichtbare Tickets. Ziel gleich Quellticket wird immer abgelehnt.

## Einstellungen

Administration → Plugins → Redmine Move Comments plugin → Konfigurieren (gespeichert in `Setting.plugin_redmine_move_comments`). Wirkt sofort.

| Schlüssel | Standard | Bedeutung |
|---|---|---|
| `show_user_tickets` | `0` | Liste „Ihre Tickets mit Kommentaren“ im Formular anzeigen |
| `enable_ticket_search` | `0` | Ticketsuche im Formular |
| `show_owned_tickets` | `0` | In der Liste die dem Benutzer zugewiesenen Tickets berücksichtigen |
| `show_commented_tickets` | `1` | In der Liste die Tickets berücksichtigen, in denen der Benutzer kommentiert hat |
| `show_project_info` | `0` | Projektnamen bei jedem Ticket der Liste anzeigen |
| `redirect_after_move` | `0` | Nach erfolgreichem Verschieben ins Zielticket wechseln |
| `suppress_move_notifications` | `0` | Beim Verschieben keine Benachrichtigungsmail an Beobachter, Zugewiesene und Erwähnte des Zieltickets senden; aus: wie ein neuer Kommentar |
| `require_private_note_permission_on_move` | `0` | Private Notiz nur verschieben, wenn der Benutzer im Zielprojekt `set_notes_private` hat; aus: wie bisher genügt das Recht zum Kommentieren |
| `subticket_move_enabled` | kein Standardwert | Ziehen in Untertickets einschalten; Rückfall siehe unten |

Die Standardwerte gelten nur, solange noch nichts gespeichert wurde (Neuinstallation). Fehlt ein Schlüssel im gespeicherten Hash (Bestandsinstallation, nicht angehaktes Feld), gilt er als aus; er wird nicht aus den Standardwerten ergänzt.

`subticket_move_enabled` steht bewusst nicht in den Vorgabewerten. Ist er in move_comments nie gespeichert worden, gilt lesend der Wert gleichen Namens aus `Setting.plugin_redmine_journal_navigator` (nur gelesen, nie dorthin geschrieben); fehlt auch der, oder ist journal_navigator nicht installiert, ist die Funktion aus. Ein einmal gespeicherter eigener Wert (auch `0`) gilt allein. Das Formular zeigt den wirksamen Wert. Zentral gelesen wird er über `RedmineMoveComments::Settings.subticket_move_enabled?`; die übrigen über `RedmineMoveComments::Settings`.

Keine Einstellung enthält Geheimnisse.

## Schnittstellen

### Hooks

Das Plugin ruft keine anderen Plugins direkt auf. Andere Plugins hängen sich an seine Hooks (Listener-Klasse `MoveCommentsHooks`, Name ist Vertrag).

| Hook | Wann | Kontextschlüssel |
|---|---|---|
| `controller_journals_edit_post` | Einstieg zum Verschieben (vom Bearbeiten-Formular, vom Ziehen und vom mail_handler gerufen) | `journal`, `params` (mit `params['new_issue_id']`), bei Anfragen von Benutzern zusätzlich `controller`, `request` (und `project`) |
| `move_comments_before_source_cleanup` | In der Transaktion, nachdem das neue Journal gespeichert und die Anhänge umgehängt sind, unmittelbar bevor das Quell-Journal gelöscht oder geleert wird. Hier gehören Daten hin, die am Quell-Journal hängen und beim Löschen verloren gingen. Ein Fehler im Listener macht das ganze Verschieben rückgängig | `source_journal`, `new_journal`, `target_issue` |
| `move_comments_after_journal_move` | Nach dem Commit der Transaktion | `source_journal`, `new_journal`, `target_issue` |

Aufruf: `Redmine::Hook.call_hook(:controller_journals_edit_post, journal: journal, params: { 'new_issue_id' => '<ID>' })`. Ergebnis: das neue Journal im Zielticket bei Erfolg, sonst `nil`. Am übergebenen Journal setzt das Plugin `wrong_new_issue_id` (abgelehntes Ziel) und mit `redirect_after_move` `moved_to_issue_id`. Erfolgskriterium der Aufrufer: Das Quell-Journal ist danach gelöscht oder hat keine Notiz mehr. Weitere Hooks, die das Plugin vom Kern nutzt: `view_journals_notes_form_after_notes`, `view_journals_update_js_bottom`, `view_layouts_base_html_head`, `view_layouts_base_body_bottom`. Die Hook-Namen, die Kontextschlüssel und `move_journal_to_issue` sind Verträge mit Nachbar-Plugins und ändern sich nur mit Eintrag in `update-change.md`.

### Routen

| Methode | Pfad | Zweck | Zugriff |
|---|---|---|---|
| GET | `/move_comments_search/issues` | Ticketsuche, JSON-Liste `[{id, subject, project}]` | Anmeldung |
| GET | `/move_comments_search/check_issue_project` | Projekt und Betreff eines Tickets für die Projektwarnung; unbekannt: 404 `{error: 'not_found'}` | Anmeldung |
| POST | `/journal_navigator/move_comment` | Ziehen in ein Unterticket (Parameter `journal_id`, `target_issue_id`; Antwort `{ok, journal_id, target_issue_id}` oder `{ok: false, error}`) | Anmeldung, Einstellung `subticket_move_enabled`, Recht zum Bearbeiten des Kommentars |
| POST | `/mail_handler/distributor/move_comment` | Kommt von `redmine_mail_handler`, nicht von diesem Plugin; ruft den Hook `controller_journals_edit_post` | siehe mail_handler |

Der Pfad `/journal_navigator/move_comment` bleibt aus Kompatibilitätsgründen bestehen und gehört seit der Konsolidierung K3 diesem Plugin (Routenname `move_comments_drag_move_comment`, Controller `MoveCommentsDragController`). Statuscodes des Ziehens: 403 (Funktion aus, kein Recht, Quelle nicht sichtbar), 404 (Kommentar oder Ziel fehlt), 422 (kein Ticket-Kommentar, Ziel kein Unterticket, Ziel vom Hook abgelehnt), 500 (Fehler, Meldung im JSON), 200. Die Adressen kommen aus den Routen-Helfern und tragen das Präfix von `relative_url_root`.

### Ziehen in Untertickets

- **Einstellung** `subticket_move_enabled` (siehe oben).
- **Oberfläche** `assets/javascripts/move_comments_drag.js` mit `window.RedmineCommentMove.apply(opts)` (wiederholbar). Die Konfiguration steht als JSON im Datenattribut `data-mc-drag-config` des Elements `#mc-drag-config` (Schlüssel `enabled`, `moveUrl`, `targets`, `i18n`). Bei aktivem Modus trägt `body` die Klasse `jn-move-active`; sie ist Schnittstelle (`journal_collapse.js` von journal_navigator prüft sie) und bleibt unverändert. Der Browser merkt die Wahl des Modus unter `localStorage['jn_move_mode']`.
- **Alter journal_navigator:** Bringt er noch seine eigene Oberfläche (`assets/javascripts/comment_move.js`) mit, zeigt move_comments keine zweite und schreibt beim Start eine Warnung ins Log. Seine eigene Route für denselben Pfad gewinnt, solange sie besteht.

## Zusammenspiel mit anderen Plugins

- **redmine_mail_handler:** Sein Listener `MailHandlerHooks` hängt im Hook `move_comments_after_journal_move` die Marker-Zeile (`mail_handler_journal_mails`) auf das neue Journal und Ticket um. Ohne mail_handler gibt es keinen Marker. Das Partial `issues/_mail_handler_info` liefert der mail_handler selbst. Die Verteiler-Ansicht und die Automatismen rufen das Verschieben über `controller_journals_edit_post` ohne `controller`/`request` (keine Rechteprüfung); die Route `/mail_handler/distributor/move_comment` gehört dem mail_handler.
- **redmine_sendmail:** Sein Listener `RedmineSendmail::Hooks::MoveHook` hängt im Hook `move_comments_before_source_cleanup` die Zeilen des Versandprotokolls (`RedmineSendmailDispatch`, „Per E-Mail versendet an“) auf das neue Journal, Ticket und Projekt um.
- **redmine_journal_navigator:** Das Ziehen gehört seit K3 zu move_comments. journal_navigator liefert nur noch den Rückfallwert der Einstellung, die Klasse `jn-move-active` wird von ihm gelesen. Er soll `comment_move.js`, die Route und die Einstellung abgeben.

### Mischbetrieb

| Kombination | Verhalten |
|---|---|
| neu + mail_handler alt (ohne eigenes Partial) | Kompat-Pfad `app/views_compat` wird beim Start angehängt (Warnung im Log `[redmine_move_comments]`), Ticketseiten bleiben erreichbar, Marker wandert über den Listener |
| neu + mail_handler neu oder fehlend | kein Kompat-Pfad; ohne mail_handler kein Marker |
| neu + sendmail neu | Zeilen wandern über den Hook |
| neu + sendmail alt | Zeilen gehen verloren (gelöscht oder ohne Journal). move_comments schreibt eine Warnung mit Journal-Nummern und Zeilenzahl ins Log; das Verschieben läuft weiter. Abhilfe: sendmail aktualisieren |
| neu + journal_navigator alt (mit `comment_move.js`) | nur die alte Oberfläche (Schutz gegen doppeltes Ziehen-UI), Warnung im Log; die alte Route bedient den Pfad |
| neu + journal_navigator neu oder fehlend | Oberfläche und Endpunkt von move_comments |

Nicht wiederherstellbar: Versandzeilen des alten sendmail nach dem Löschen. Die Kompat-Datei und der Schutz gegen das alte Ziehen-UI sind Übergangscode.

## Tests

In der Testumgebung auf einem Wegwerf-Stapel: `scripts/test-variant.sh redmine_move_comments <Verzeichnis> [--with <plugin>,...] [--with-dir <plugin>=<Verzeichnis>] --slot <n> --out <Datei>`.
Direkt in einer Redmine-Instanz: `bundle exec rake redmine:plugins:test NAME=redmine_move_comments RAILS_ENV=test`.
Browsertests (Playwright) liegen unter `test/browser` (`node test/browser/move_comments_browser_test.mjs --base <Adresse> --tools <test-env/tools>`, ebenso `move_comments_drag_browser_test.mjs`).
Testdaten sind synthetisch; Mails gehen nie hinaus, die Tests lesen sie aus `ActionMailer::Base.deliveries`.

## Version und Änderungen

Eine Quelle: `RedmineMoveComments::VERSION` in `lib/redmine_move_comments.rb`; `init.rb` liest sie. `update-change.md` trägt dieselbe Version im Kopf und beschreibt die Änderungen für Anwender; ein Test prüft die Übereinstimmung.

## Lizenz

Der Lizenztext steht in `License.md` (Copyright 2015 Mikhail Voronyuk, www.3soft.ru).
