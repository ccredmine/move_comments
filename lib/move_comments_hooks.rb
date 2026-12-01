# frozen_string_literal: true

# Hook-Klasse des Plugins: Verschieben von Kommentaren zwischen Tickets.
#
# VERTRAG (von Nachbar-Plugins genutzt: mail_handler, journal_navigator, sendmail; nicht aendern):
#
# Klasse und Hook-Namen
#   MoveCommentsHooks, :controller_journals_edit_post, :view_journals_notes_form_after_notes,
#   :view_journals_update_js_bottom und die beiden Hooks, die das Plugin selbst ruft (Kontext jeweils genau
#   source_journal, new_journal, target_issue):
#   - :move_comments_before_source_cleanup (K5b): INNERHALB der Transaktion, nach dem Umhaengen der Anhaenge und
#     dem Neuladen des Quell-Journals, unmittelbar vor dem Aufraeumen (destroy bzw. Notiz leeren). Dort muss ein
#     Plugin Daten umhaengen, die sonst mit dem Quell-Journal verloren gehen (z. B. before_destroy in sendmail).
#     Ein Fehler im Listener rollt das ganze Verschieben zurueck und wird weitergereicht (alles oder nichts).
#   - :move_comments_after_journal_move: nach dem Commit (siehe unten).
#   Die private Methode move_journal_to_issue(source_journal, target_issue) wird von Tests der Nachbar-Plugins
#   per send aufgerufen; Name und Argumente bleiben.
#
# Aufruf des Verschiebens: Redmine::Hook.call_hook(:controller_journals_edit_post, journal: <Journal>,
#   params: { 'new_issue_id' => '<ID>' }[, controller: ..., request: ...])
#   - Mit controller oder request im Kontext (Anfrage eines Benutzers) gelten die Rechte von User.current
#     im Zielticket (sichtbar, add_issue_notes, bei privater Notiz set_notes_private).
#   - Ohne beides (Systemaufruf, z. B. mail_handler-Automatik) wird kein Recht geprueft.
#
# Ergebnis (am Journal, das uebergeben wurde, und als Rueckgabewert)
#   - Kein Verschiebewunsch (leere ID): Rueckgabe nil, wrong_new_issue_id nil.
#   - Ziel ungueltig, nicht erlaubt, gleich dem Quellticket oder das neue Journal nicht speicherbar:
#     journal.wrong_new_issue_id = eingegebene ID (Anzeige als Hinweis), nichts wird verschoben, Rueckgabe nil.
#   - Erfolg: Rueckgabe ist das neue Journal im Zielticket (Q06); mit Einstellung redirect_after_move=1
#     ausserdem journal.moved_to_issue_id = ID des Zieltickets. Das Quell-Journal ist danach zerstoert oder
#     hat keine Notiz mehr (Erfolgskriterium der Konsumenten: remaining.nil? || remaining.notes.blank?).
#   - Fehler in der Transaktion (Q03) werden nach dem Rollback als Ausnahme weitergereicht. Das ist gewollt
#     (alles oder nichts) und weicht von Code-Standard Abschnitt 10 ab: controller_journals_edit_post faengt
#     bewusst nichts ab.
#
# Die Accessoren wrong_new_issue_id und moved_to_issue_id am Journal stellt
# RedmineMoveComments::Patches::JournalPatch.
class MoveCommentsHooks < Redmine::Hook::Listener
  # Anzahl der Tickets in der Liste "eigene Tickets" des Formulars.
  TICKET_LIST_LIMIT = 15

  # Rendert das Formularfeld "Kommentar zu anderem Ticket verschieben" unter dem Notizfeld der Bearbeitung.
  #
  # @param context [Hash] Hook-Kontext mit :controller und :journal
  # @return [String] HTML des Formularfelds, '' ohne Controller oder bei einem Renderfehler
  def view_journals_notes_form_after_notes(context = {})
    return '' unless context[:controller]

    context[:controller].render_to_string(partial: 'notes_edit', locals: form_locals(context[:journal]))
  rescue StandardError => e
    RedmineMoveComments.log(:error, "form field not rendered: #{RedmineMoveComments.describe_error(e)}")
    ''
  end

  # Verarbeitet das Bearbeitungsformular und verschiebt den Kommentar, wenn eine Ziel-ID angegeben ist.
  #
  # @param context [Hash] Hook-Kontext mit :journal, :params (und :controller oder :request bei Anfragen)
  # @return [Journal, nil] das neue Journal im Zielticket bei Erfolg, sonst nil (siehe VERTRAG oben)
  def controller_journals_edit_post(context = {})
    journal = context[:journal]
    return unless journal && context[:params]

    journal.wrong_new_issue_id = nil
    new_issue_id = context[:params]['new_issue_id']
    return if new_issue_id.blank?

    target_issue = find_target_issue(new_issue_id, acting_user(context), journal)
    new_journal = target_issue && move_journal_to_issue(journal, target_issue)
    return reject_move(journal, new_issue_id) unless new_journal

    journal.moved_to_issue_id = target_issue.id if RedmineMoveComments::Settings.bool('redirect_after_move')
    new_journal
  end

  # Liefert nach einem abgelehnten Verschieben das Hinweis-JavaScript, nach einem erfolgreichen mit
  # Einstellung redirect_after_move die Weiterleitung. Wird am Ende der Antwort auf das Speichern gerufen.
  #
  # @param context [Hash] Hook-Kontext mit :journal und :controller
  # @return [String, nil] JavaScript oder nil, wenn nichts auszugeben ist
  def view_journals_update_js_bottom(context = {})
    journal = context[:journal]
    controller = context[:controller]
    return unless journal && controller

    if journal.wrong_new_issue_id.present?
      return controller.render_to_string(
        partial: 'notes_error',
        locals:  { wrong_new_issue_id: journal.wrong_new_issue_id, journal_id: journal.id }
      )
    end

    redirect_script(controller, journal.moved_to_issue_id)
  rescue StandardError => e
    RedmineMoveComments.log(:error, "update script not rendered: #{RedmineMoveComments.describe_error(e)}")
    nil
  end

  private

  # --- Formular ------------------------------------------------------------------------------------

  # Variablen fuer das Partial notes_edit.
  #
  # @param journal [Journal, nil] das bearbeitete Journal
  # @return [Hash]
  def form_locals(journal)
    origin_issue = journal&.journalized
    show_user_tickets = RedmineMoveComments::Settings.bool('show_user_tickets')

    {
      journal_id:           journal&.id,
      user_tickets:         show_user_tickets ? user_tickets_for(journal, origin_issue) : [],
      show_user_tickets:    show_user_tickets,
      enable_ticket_search: RedmineMoveComments::Settings.bool('enable_ticket_search'),
      show_project_info:    RedmineMoveComments::Settings.bool('show_project_info'),
      origin_project_id:    origin_issue&.project_id,
      origin_project_name:  origin_issue&.project&.name
    }
  end

  # Tickets, die im Formular als eigene Tickets angeboten werden: nur im Ursprungsprojekt.
  def user_tickets_for(journal, origin_issue)
    get_user_tickets(journal&.user || User.current, origin_issue&.project_id, origin_issue&.id)
  end

  # Tickets, in denen der Benutzer kommentiert hat oder die ihm zugewiesen sind.
  #
  # @param user [User] der Benutzer, dessen Tickets gesucht werden
  # @param project_id [Integer, nil] nur Tickets dieses Projekts
  # @param exclude_issue_id [Integer, nil] das Ursprungsticket gehoert nicht in die Liste (Q26)
  # @return [Array<Hash>] ID, Betreff (und Projektname mit Einstellung show_project_info); nur Tickets, die der
  #   angemeldete Benutzer sehen darf (Q05 der Befundliste)
  def get_user_tickets(user, project_id = nil, exclude_issue_id = nil)
    return [] unless user

    issue_ids = candidate_issue_ids(user)
    return [] if issue_ids.empty?

    query = Issue.visible(User.current).joins(:project).where(id: issue_ids)
    query = query.where(project_id: project_id) if project_id.present?
    query = query.where.not(id: exclude_issue_id) if exclude_issue_id.present?
    ticket_rows(query.order(:id).limit(TICKET_LIST_LIMIT))
  end

  # IDs der Tickets mit Kommentar des Benutzers und/oder Zuweisung an ihn, je nach Einstellung.
  def candidate_issue_ids(user)
    ids = []
    ids.concat(commented_issue_ids(user)) if RedmineMoveComments::Settings.bool('show_commented_tickets')
    ids.concat(Issue.where(assigned_to_id: user.id).pluck(:id)) if RedmineMoveComments::Settings.bool('show_owned_tickets')
    ids.uniq
  end

  def commented_issue_ids(user)
    Journal.joins(:issue)
           .where(user_id: user.id, journalized_type: 'Issue')
           .where.not(notes: [nil, ''])
           .distinct
           .pluck(:journalized_id)
  end

  def ticket_rows(query)
    if RedmineMoveComments::Settings.bool('show_project_info')
      query.pluck(:id, :subject, 'projects.name').map { |id, subject, project| { id: id, subject: subject, project: project } }
    else
      query.pluck(:id, :subject).map { |id, subject| { id: id, subject: subject } }
    end
  end

  # --- Ziel ----------------------------------------------------------------------------------------

  # Merkt die abgelehnte Ziel-ID am Journal (Anzeige als Hinweis, siehe view_journals_update_js_bottom).
  #
  # @return [nil]
  def reject_move(journal, new_issue_id)
    journal.wrong_new_issue_id = new_issue_id
    nil
  end

  # Der handelnde Benutzer, dessen Rechte beim Verschieben gelten (Q01).
  # Nur wenn der Hook aus einer Anfrage heraus gerufen wird (Kontext enthaelt controller oder request,
  # z. B. PUT /journals/:id, journal_navigator, mail_handler-Verteiler), wird User.current geprueft.
  # Die mail_handler-Automatik ruft den Hook ohne Controller und ohne Benutzerkontext: sie ist ein
  # Systemaufruf und wird nicht blockiert (Rueckgabe nil = keine Pruefung).
  #
  # @param context [Hash] Hook-Kontext
  # @return [User, nil]
  def acting_user(context)
    return nil unless context[:controller] || context[:request]

    User.current
  end

  # Normalisiert die eingegebene Ziel-ID (Q14): Leerraum und ein fuehrendes "#" werden entfernt
  # (die Suche liefert "#123" ebenfalls so), danach muss die Eingabe eine reine positive Ganzzahl sein.
  # "12abc", "-5", "1.5" oder "abc" ergeben nil (vorher las Rails "12abc" als Ticket 12).
  #
  # @param raw [String, Integer, nil] Eingabe
  # @return [Integer, nil] Ticket-ID oder nil, wenn die Eingabe keine gueltige ID ist
  def normalize_issue_id(raw)
    text = raw.to_s.strip.delete_prefix('#').strip
    return nil unless text.match?(/\A\d+\z/)

    id = text.to_i
    id.positive? ? id : nil
  end

  # Findet das Zielticket zur eingegebenen ID.
  #
  # Die ID wird zuerst normalisiert (Q14). Mit Benutzer (Aufruf aus einer Anfrage, Q01): das Ticket muss
  # fuer ihn sichtbar sein, er muss dort Kommentare hinzufuegen duerfen (Recht add_issue_notes im
  # Zielprojekt) und bei privater Notiz auch set_notes_private. Jeder Verstoss ergibt nil, wie bei einem
  # unbekannten Ticket (kein Hinweis darauf, ob das Ticket existiert). Dasselbe gilt, wenn das Ziel das
  # Quellticket des Journals ist (auch bei Systemaufrufen).
  #
  # @param issue_id [String, Integer] die eingegebene Ziel-ID
  # @param user [User, nil] der handelnde Benutzer oder nil (Systemaufruf ohne Rechtepruefung)
  # @param journal [Journal, nil] das zu verschiebende Journal (fuer die private Kennzeichnung)
  # @return [Issue, nil] das Ticket oder nil, wenn es fehlt, ungueltig oder nicht erlaubt ist
  def find_target_issue(issue_id, user = nil, journal = nil)
    id = normalize_issue_id(issue_id)
    return nil if id.nil? || source_issue?(journal, id)
    return Issue.find_by(id: id) unless user

    issue = Issue.visible(user).find_by(id: id)
    issue if issue && target_allowed?(issue, user, journal)
  rescue ActiveRecord::RecordNotFound, ActiveModel::RangeError, ArgumentError
    nil
  end

  # Ziel gleich Quellticket: waere ein Verschieben auf der Stelle (neue Journal-ID, alter Anker bricht,
  # erneute Benachrichtigung). Wie ein unbekanntes Ziel behandeln, nichts aendert sich (Q01/Q26).
  def source_issue?(journal, issue_id)
    journal.present? && journal.journalized_type == 'Issue' && journal.journalized_id == issue_id
  end

  def target_allowed?(issue, user, journal)
    return false unless issue.notes_addable?(user)

    !journal&.private_notes? || user.allowed_to?(:set_notes_private, issue.project)
  end

  # --- Verschieben ---------------------------------------------------------------------------------

  # Verschiebt einen Kommentar (Journal) in ein anderes Ticket.
  #
  # Neues Journal, Umhaengen der Anhaenge, Umhaengen der Zeilen der Nachbar-Plugins und Aufraeumen des
  # Quell-Journals laufen in EINER Transaktion (Q03): bricht ein Schritt ab, wird alles zurueckgerollt
  # und der Fehler an den Aufrufer weitergereicht (kein Teilzustand mit doppeltem Kommentar). Der Hook
  # :move_comments_after_journal_move wird erst NACH dem Commit gerufen, damit Listener nie einen
  # Zustand sehen, der noch zurueckgerollt werden kann, und keine Mail/Verarbeitung fuer einen
  # zurueckgerollten Move entsteht.
  #
  # @param source_journal [Journal] das zu verschiebende Journal
  # @param target_issue [Issue] das Zielticket
  # @return [Journal, nil] das neue Journal oder nil, wenn es nicht gespeichert werden konnte (Q06, Q07)
  def move_journal_to_issue(source_journal, target_issue)
    # requires_new: echte Transaktion bzw. Savepoint, auch wenn der Aufrufer bereits in einer Transaktion
    # steht (Tests mit Transaktions-Fixtures, mail_handler-Automatik)
    new_journal = Journal.transaction(requires_new: true) do
      perform_journal_move(source_journal, target_issue)
    end
    return nil unless new_journal

    log_move(source_journal, new_journal, target_issue)
    notify_listeners(source_journal, new_journal, target_issue)
    new_journal
  end

  # Spur des Verschiebens im Log (Q04): nur IDs, kein Kommentartext.
  def log_move(source_journal, new_journal, target_issue)
    RedmineMoveComments.log(
      :info,
      "Journal ##{source_journal.id} of issue ##{source_journal.journalized_id} moved to " \
      "issue ##{target_issue.id} as journal ##{new_journal.id} by user ##{User.current.id}"
    )
  end

  # Meldet das Verschieben anderen Plugins (z. B. redmine_comment_pdftopng). Der Hook feuert erst nach dem
  # Commit, wenn Anhaenge und deren JournalDetails am neuen Journal haengen; Listener duerfen es gefahrlos lesen.
  def notify_listeners(source_journal, new_journal, target_issue)
    Redmine::Hook.call_hook(
      :move_comments_after_journal_move,
      source_journal: source_journal,
      new_journal:    new_journal,
      target_issue:   target_issue
    )
  end

  # Meldet den Plugins der Nachbar-Daten, dass das Quell-Journal gleich aufgeraeumt wird (K5b). Laeuft innerhalb der
  # Transaktion; die Listener sehen das neue Journal (gespeichert), die umgehaengten Anhaenge und das Quell-Journal
  # noch unveraendert (Notiz und uebrige Details). Sie duerfen Daten umhaengen, aber das Quell-Journal nicht
  # selbst zerstoeren.
  def notify_before_cleanup(source_journal, new_journal, target_issue)
    Redmine::Hook.call_hook(
      :move_comments_before_source_cleanup,
      source_journal: source_journal,
      new_journal:    new_journal,
      target_issue:   target_issue
    )
  end

  # Die Schritte des Verschiebens; muss innerhalb der Transaktion von move_journal_to_issue laufen.
  #
  # @return [Journal, nil] das neue Journal oder nil, wenn es nicht gespeichert werden konnte
  def perform_journal_move(source_journal, target_issue)
    new_journal = build_moved_journal(source_journal, target_issue)
    return log_not_saved(new_journal, source_journal, target_issue) unless new_journal.save

    move_attachments(source_journal, new_journal, target_issue)
    # Neu laden, damit die entfernten Details nicht mehr zaehlen
    source_journal.reload
    relink_sendmail_dispatches(source_journal, new_journal, target_issue)
    relink_mail_handler_marker(source_journal, new_journal, target_issue)
    notify_before_cleanup(source_journal, new_journal, target_issue)
    clean_up_source_journal(source_journal)
    touch_target_issue(target_issue)
    new_journal
  end

  # Das neue Journal im Zielticket (noch nicht gespeichert).
  def build_moved_journal(source_journal, target_issue)
    new_journal = Journal.new(
      journalized_id:   target_issue.id,
      journalized_type: source_journal.journalized_type,
      user_id:          source_journal.user_id,
      notes:            source_journal.notes,
      private_notes:    source_journal.private_notes,
      created_on:       source_journal.created_on,
      # Wer verschoben hat (Q04): die Anzeige "bearbeitet von ..." nennt ihn; bei Systemaufrufen ohne
      # angemeldeten Benutzer bleibt das Feld leer
      updated_by_id:    (User.current.logged? ? User.current.id : nil)
    )
    # Verschieben ist kein neuer Kommentar (Q05, Befund Q02 der Liste): keine Kern-Benachrichtigung
    # ("<Autor> hat aktualisiert") an Beobachter, Zugewiesene und Erwaehnte des Zieltickets und keine
    # Mail unter dem Namen des Originalautors. Der Autor wird weiterhin als Beobachter eingetragen,
    # wenn der Kern das fuer neue Kommentare vorsieht (add_watcher).
    new_journal.notify = false
    new_journal
  end

  # Z. B. leere Notiz ohne Details: der Kern speichert ein solches Journal nicht (Q07). Nichts wurde
  # veraendert; nur IDs loggen, kein Kommentartext.
  #
  # @return [nil]
  def log_not_saved(new_journal, source_journal, target_issue)
    RedmineMoveComments.log(
      :warn,
      "Journal ##{source_journal.id} was not moved to issue ##{target_issue.id}: " \
      "new journal not saved (#{new_journal.errors.full_messages.presence&.join(', ') || 'empty note'})"
    )
    nil
  end

  # Haengt die Anhaenge, die das Quell-Journal in seinen Details nennt, ans Zielticket und legt deren
  # Details am neuen Journal neu an, damit der Verlauf stimmt. Die Details am Quell-Journal werden entfernt.
  def move_attachments(source_journal, new_journal, target_issue)
    source_journal.details.select { |detail| detail.property == 'attachment' }.each do |detail|
      attachment = Attachment.find_by(id: detail.prop_key.to_i)
      next unless attachment && attachment_of_source_issue?(attachment, source_journal)

      attachment.container = target_issue
      attachment.save!
      JournalDetail.create!(journal: new_journal, property: detail.property, prop_key: detail.prop_key, value: detail.value)
      detail.destroy
    end
  end

  # Nur Anhaenge des Quelltickets werden umgehaengt (Q03): ein Detail darf keinen fremden Anhang mitnehmen.
  def attachment_of_source_issue?(attachment, source_journal)
    attachment.container_type == source_journal.journalized_type && attachment.container_id == source_journal.journalized_id
  end

  # Haengt die Zeilen des Versandprotokolls von redmine_sendmail (Abzeichen "versendet") auf das neue
  # Journal und das Zielticket um. Das muss vor dem Loeschen des Quell-Journals geschehen, weil das
  # before_destroy des sendmail-Plugins die Zeilen sonst loescht.
  def relink_sendmail_dispatches(source_journal, new_journal, target_issue)
    return unless defined?(RedmineSendmailDispatch)

    # update_all: Tabelle des Nachbar-Plugins, nur Fremdschluessel werden umgeschrieben, keine Validierung noetig
    RedmineSendmailDispatch
      .where(journal_id: source_journal.id)
      .update_all( # rubocop:disable Rails/SkipsModelValidations
        journal_id: new_journal.id,
        issue_id:   target_issue.id,
        project_id: target_issue.project_id
      )
  end

  # Haengt die Marker-Zeile von redmine_mail_handler ("dieser Kommentar kam per E-Mail", Tabelle
  # mail_handler_journal_mails) auf das neue Journal und das Zielticket um, BEVOR das Quell-Journal zerstoert
  # wird. Die Zeile ist nur ueber journal_id verknuepft (kein Fremdschluessel, kein dependent-Callback) und
  # bliebe sonst als Waise stehen. Der Hook des mail_handler darf die Aktualisierung danach wiederholen;
  # update_all auf null Zeilen schadet nicht. Ein Fehler hier darf das Verschieben selbst nie abbrechen.
  def relink_mail_handler_marker(source_journal, new_journal, target_issue)
    return unless defined?(MailHandlerJournalMail) && MailHandlerJournalMail.table_exists?

    # update_all: Tabelle des Nachbar-Plugins, nur Fremdschluessel werden umgeschrieben, keine Validierung noetig
    MailHandlerJournalMail
      .where(journal_id: source_journal.id)
      .update_all(journal_id: new_journal.id, issue_id: target_issue.id) # rubocop:disable Rails/SkipsModelValidations
  rescue StandardError => e
    RedmineMoveComments.log(
      :warn,
      "Could not re-point mail_handler_journal_mails row from journal ##{source_journal.id} " \
      "to journal ##{new_journal.id}: #{RedmineMoveComments.describe_error(e)}"
    )
  end

  # Raeumt das Quell-Journal auf: ohne Details wird es geloescht, sonst nur die Notiz entfernt.
  def clean_up_source_journal(source_journal)
    if source_journal.details.empty?
      source_journal.destroy
    else
      source_journal.update(notes: nil)
    end
  end

  # Das Zielticket gilt jetzt als geaendert (Q04): sonst erscheint der neue Kommentar, ohne dass
  # updated_on des Tickets (Listen, Sortierung, "zuletzt aktualisiert") sich bewegt.
  def touch_target_issue(target_issue)
    # update_column: bewusst ohne Callbacks, Validierung und Journal des Kerns (keine Benachrichtigung)
    target_issue.update_column(:updated_on, Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # --- Weiterleitung -------------------------------------------------------------------------------

  # Skript der Weiterleitung zum Zielticket (Q09): Pfad vom Routen-Helfer des Controllers (beruecksichtigt
  # relative_url_root), als JS-Zeichenkette kodiert.
  #
  # @return [String, nil] nil ohne Ziel oder bei ausgeschalteter Einstellung redirect_after_move
  def redirect_script(controller, moved_to_issue_id)
    return nil unless moved_to_issue_id.present? && RedmineMoveComments::Settings.bool('redirect_after_move')

    "window.location = #{controller.issue_path(moved_to_issue_id).to_json};"
  end
end
