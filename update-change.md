---
title: "Move Comments – Anschluss an das Basis-Plugin ccredmine_base (Pflicht-Abhängigkeit)"
version: "0.5.0"
---

# Move Comments 0.5.0

Dieses Plugin braucht ab dieser Version das Basis-Plugin `ccredmine_base` (Version 1.0.0 oder höher). Die Basis muss **vor** diesem Plugin installiert sein; fehlt sie, startet Redmine nicht und meldet „redmine_move_comments plugin requires the ccredmine_base plugin“ (Redmine::PluginRequirementError). Für Anwender ändert sich sonst nichts: Das Verschieben, das Ziehen auf Untertickets, die Einstellungen, die Adressen und die Hooks für Nachbar-Plugins verhalten sich wie in 0.4.0.

## Geändert
- **Abhängigkeit:** `ccredmine_base` ist Pflicht. Reihenfolge beim Ausrollen: erst `ccredmine_base`, dann die übrigen Plugins der Kette. Die Basis kann beim Zurücknehmen dieses Plugins stehen bleiben.
- **Technisch:** Log, Zugriff auf die eigenen Einstellungen, die Prüfung auf das Recht „Notizen als privat markieren“ im Zielprojekt, die Prüfung, ob journal_navigator installiert ist, das CSRF-Token der Ziehen-Oberfläche und mehrere Farbwerte der Ziehen-Oberfläche kommen aus der Basis. Einzige sichtbare Folge: Das Log maskiert Werte hinter Schlüsselwörtern wie „password“ oder „token“ und entfernt Zeilenumbrüche aus den Meldungen.

# Move Comments 0.4.0

Das Verschieben von Kommentaren prüft jetzt die Rechte am Zielticket und läuft ganz oder gar nicht. Beim Verschieben von Mails und privaten Kommentaren verhält sich das Plugin weiterhin wie bisher; die strengeren Varianten lassen sich in zwei neuen Einstellungen einschalten. Das Ziehen eines Kommentars auf ein Unterticket, bisher Teil von journal_navigator, gehört jetzt zu diesem Plugin. Sie finden alles wie bisher beim Bearbeiten eines Kommentars; das Ziehen steht auf Ticketseiten mit Untertickets bereit (Einstellung „Ziehen in Untertickets aktivieren“).

## Neu
- **Ziehen in Untertickets:** Auf einer Ticketseite mit sichtbaren Untertickets lässt sich ein Kommentar auf ein Unterticket ziehen oder dort aus einer Auswahlliste wählen. Die Funktion läuft ohne journal_navigator. Einschalten unter Administration → Plugins → Konfigurieren („Ziehen in Untertickets aktivieren“). Wurde die Einstellung dort noch nie gespeichert, gilt der bisherige Wert aus journal_navigator; ohne ihn ist die Funktion aus.
- **Zwei neue Einstellungen** (Administration → Plugins → Konfigurieren, beide aus):
  - „Beim Verschieben benachrichtigen unterdrücken“ (`suppress_move_notifications`): Ist sie an, geht beim Verschieben keine Benachrichtigungsmail an Beobachter, Zugewiesene und Erwähnte des Zieltickets. Aus (Vorgabe): wie bisher wird wie bei einem neuen Kommentar benachrichtigt.
  - „Private Notiz nur mit Recht im Zielprojekt verschieben“ (`require_private_note_permission_on_move`): Ist sie an, braucht ein Benutzer für eine private Notiz im Zielprojekt das Recht, Notizen als privat zu markieren; die regulären Verschiebungen des mail_handler-Verteilers werden dann ohne dieses Recht abgelehnt. Aus (Vorgabe): wie bisher genügt das Recht zum Kommentieren, und die Notiz bleibt privat.
- **Suche und Ticketliste funktionieren:** Das Suchfeld für Tickets und die Warnung „Anderes Projekt“ beim Wechsel in ein anderes Projekt lieferten zuvor keine Treffer (die Adressen waren nicht erreichbar). Sie arbeiten jetzt.
- **Mehrere offene Formulare:** Zwei Bearbeitungsformulare auf einer Seite stören sich nicht mehr.
- **Tastaturbedienung:** Suchfeld und Trefferliste lassen sich mit Pfeiltasten, Enter und Escape bedienen; der Warndialog nimmt den Fokus auf und gibt ihn zurück.
- **Fehlerhinweis im Kommentar:** Ein abgelehntes Verschieben zeigt den Hinweis im Kommentar statt in einem Browser-Fenster.
- **Spanisch und Französisch** sind vollständig übersetzt (bisher nur drei Texte).
- **Schnittstellen für andere Plugins:** Neuer Hook `move_comments_before_source_cleanup` (Kontext `source_journal`, `new_journal`, `target_issue`). Er feuert innerhalb der Transaktion kurz bevor der ursprüngliche Kommentar entfernt wird; sendmail hängt dort seine Versandprotokoll-Zeilen um.

## Geändert
- **Rechte am Ziel:** Das Zielticket muss für Sie sichtbar sein, im Zielprojekt müssen Sie Kommentare hinzufügen dürfen (bei privaten Kommentaren zusätzlich private Kommentare setzen nur mit der Einstellung `require_private_note_permission_on_move`). Sonst erscheint „Falsche Ziel-Ticket-ID“ und nichts wird verschoben. Das Zielticket darf nicht das Quellticket sein. Automatische Aufrufe (zum Beispiel Regeln des mail_handler) werden nicht geprüft.
- **Eingabe der Ziel-ID:** „#12“ und Leerzeichen sind erlaubt; „12abc“, „-5“ oder „0“ gelten als ungültig (früher landete „2abc“ in Ticket 2).
- **Ganz oder gar nicht:** Verschieben, Anhänge und Umhängen der Nachbar-Daten laufen in einer Transaktion. Ein Fehler hinterlässt keinen doppelten Kommentar und keine halb verschobenen Anhänge. Umgehängt werden nur Anhänge des Quelltickets.
- **Einstellungen ohne Schlüssel gelten als aus:** Ein in den gespeicherten Einstellungen fehlender Schlüssel wird nicht mehr durch den Vorgabewert ersetzt. Dadurch lässt sich „Kommentierte Tickets anzeigen“ wieder ausschalten und eine Bestandsinstallation verhält sich wie vor dem Update.
- **Nachvollziehbarkeit:** Das Zielticket erhält ein neues Änderungsdatum, der Verschiebende steht als Bearbeiter am neuen Kommentar, und das Log nennt die beteiligten Nummern (ohne Text).
- **Ticketliste:** Sie zeigt nur Tickets, die Sie sehen dürfen, und nicht das Ursprungsticket.
- **Leerer Kommentar mit Ziel:** Wird der neue Kommentar nicht gespeichert (zum Beispiel leere Notiz), bleibt alles unverändert, es erscheint ein Hinweis und es gibt keine Weiterleitung ins leere Ticket.
- **Darstellung:** Das Plugin übernimmt Schrift, Farben und Abstände des Redmine-Themes; die Trefferliste hängt direkt unter dem Suchfeld. Die Einstellungsseite nutzt den Standardrahmen, die Legende heißt „Kommentare verschieben: Einstellungen“.
- **Adressen unter einem Unterpfad:** Such- und Weiterleitungsadressen berücksichtigen `relative_url_root`.

## Entfernt
- Die Verschiebe-Logik für sendmail und mail_handler steckt nicht mehr in diesem Plugin; beide hängen ihre Daten über Hooks selbst um. Dasselbe gilt für das Partial `issues/_mail_handler_info`, das jetzt der mail_handler liefert.
- Nie gerenderte Dateien (`_notes_edit.erb`, `_notes_error.js.erb` im Wurzelverzeichnis der Ansichten) und das überflüssige Gemfile (das Plugin braucht keine eigenen Gems).

## Behoben
- Die Such-Endpunkte antworteten mit 404; Suchfeld und Projektwarnung blieben ohne Wirkung.
- Zwei offene Formulare teilten sich dieselben Feld-Kennungen.
- Bei schnellem Tippen überschrieb eine langsame Suchantwort die neuere.
- Das Verschieben in ein unsichtbares oder nicht kommentierbares Ticket war möglich.
- Das Verschieben in das eigene Ticket zerstörte den Kommentar und brach den Anker.
- Beim Ziehen antwortete ein fehlendes CSRF-Token mit 500 statt 422, und die Druckregel des Stylesheets griff nie (beides Fehler des bisherigen Ziehens in journal_navigator).

## Hinweise zum Update (Administratoren)
- **Reihenfolge der Plugin-Kette:** erst `redmine_mail_handler`, dann `redmine_sendmail`, dann `redmine_move_comments`, zuletzt `redmine_journal_navigator`. Ein alter sendmail verliert beim Verschieben die Versandzeile (Warnung im Log `[redmine_move_comments]`); ein alter mail_handler wird über einen Kompat-Pfad bedient (Warnung im Log); ein alter journal_navigator behält vorerst seine eigene Ziehen-Oberfläche und Route, move_comments zeigt dann keine zweite.
- **Daten:** Es gibt keine Migration und keine Tabellen. Gespeicherte Einstellungen bleiben gültig; `subticket_move_enabled` fällt lesend auf journal_navigator zurück, bis in move_comments ein eigener Wert gespeichert ist.
- **Rückweg:** Plugin-Verzeichnis durch den alten Stand ersetzen und neu starten. Ein alter move_comments kennt weder den neuen Hook noch das Ziehen; dann fehlt das Ziehen (bei neuem journal_navigator ohne Oberfläche), und der alte move_comments hängt die Daten der Nachbarn wieder selbst um.
- **Entscheidung nötig, bewusst offen gelassen:**
  - Sollen Benachrichtigungen beim Verschieben unterdrückt (`suppress_move_notifications`) und private Notizen nur mit dem Recht im Zielprojekt verschoben werden (`require_private_note_permission_on_move`)? Beides ist ausgeschaltet; wer es einschaltet, ändert das Verhalten gegenüber dem Stand vor diesem Plugin.
  - Q04: Soll im Zielticket ein sichtbarer Vermerk „verschoben von #n“ entstehen (und im Quellticket ein Hinweis)? Bisher gibt es keinen; der Kommentar bekommt eine neue Nummer.
  - Q05: Der Autor bleibt als Beobachter des Zieltickets eingetragen, und die Ticketliste geht vom Kommentarautor aus, nicht vom Bearbeiter (höchstens 15 Tickets, nach Nummer sortiert).
  - Q03: Die Anhangsregeln des Zielprojekts (`attachments_addable?`) werden nicht geprüft. Ein Fehler in einem Listener nach dem Commit ergibt trotz erfolgtem Verschieben einen Fehler 500, und eine zuvor gespeicherte Bearbeitung des Kerns bleibt auch bei gescheitertem Verschieben stehen.
  - Q07: Der Hinweis lautet auch bei leerer Notiz „Falsche Ziel-Ticket-ID“ (eigene Meldung offen). Der mail_handler wertet „Notiz leer“ weiter als Erfolg; das gehört in dessen Plugin.
