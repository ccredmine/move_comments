# frozen_string_literal: true

# Hook class for Redmine Move Comments Plugin
# Provides functionality to move comments between issues
#
# VERTRAG (von Nachbar-Plugins genutzt: mail_handler, journal_navigator, sendmail; nicht aendern):
#
# Klasse und Hook-Namen
#   MoveCommentsHooks, :controller_journals_edit_post, :view_journals_notes_form_after_notes,
#   :view_journals_update_js_bottom und der Hook, den das Plugin selbst ruft:
#   :move_comments_after_journal_move (Kontext: source_journal, new_journal, target_issue).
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
#     journal.wrong_new_issue_id = eingegebene ID (Anzeige als Alert), nichts wird verschoben, Rueckgabe nil.
#   - Erfolg: Rueckgabe ist das neue Journal im Zielticket (Q06); mit Einstellung redirect_after_move=1
#     ausserdem journal.moved_to_issue_id = ID des Zieltickets. Das Quell-Journal ist danach zerstoert oder
#     hat keine Notiz mehr (Erfolgskriterium der Konsumenten: remaining.nil? || remaining.notes.blank?).
#   - Fehler in der Transaktion (Q03) werden nach dem Rollback als Ausnahme weitergereicht.
class MoveCommentsHooks < Redmine::Hook::Listener
  
  # Renders the 'Move comment to another issue' form field
  # This hook is called after the notes form in the journal edit view
  # 
  # @param context [Hash] The context hash containing controller and other data
  # @return [String] Rendered HTML for the move comment form field
  def view_journals_notes_form_after_notes(context = {})
    return '' unless context[:controller]
    
    origin_issue = context[:journal]&.journalized
    origin_project_id = origin_issue&.project_id
    origin_project_name = origin_issue&.project&.name

    # Get user tickets if setting is enabled, restricted to the same project
    user_tickets = []
    if show_user_tickets_enabled?
      base_user = context[:journal]&.user || User.current
      user_tickets = get_user_tickets(base_user, nil, origin_project_id, origin_issue&.id)
    end

    context[:controller].render_to_string(
      partial: 'notes_edit',
      locals: {
        user_tickets: user_tickets,
        show_user_tickets: show_user_tickets_enabled?,
        enable_ticket_search: ticket_search_enabled?,
        show_project_info: project_info_enabled?,
        origin_project_id: origin_project_id,
        origin_project_name: origin_project_name
      }
    )
  end
 
  # Processes the journal edit form submission and moves the comment if requested
  # This hook is called after a journal edit POST request
  # 
  # @param context [Hash] The context hash containing params, journal, and other data
  # @return [Journal, nil] das neue Journal im Zielticket bei Erfolg, sonst nil (siehe VERTRAG oben)
  def controller_journals_edit_post(context = {})
    return unless context[:journal] && context[:params]
    
    new_issue_id = context[:params]['new_issue_id']
    
    # Add accessor for error tracking
    context[:journal].class.module_eval { attr_accessor :wrong_new_issue_id }
    context[:journal].wrong_new_issue_id = nil
    
    return unless new_issue_id.present?
    
    current_journal = context[:journal]
    target_issue = find_target_issue(new_issue_id, acting_user(context), current_journal)
    
    if target_issue.nil?
      # Store the invalid ID for error display
      context[:journal].wrong_new_issue_id = new_issue_id
      return
    end
    
    new_journal = move_journal_to_issue(current_journal, target_issue)

    if new_journal.nil?
      # Das neue Journal wurde nicht gespeichert (Q07): Fehler melden, nicht weiterleiten
      context[:journal].wrong_new_issue_id = new_issue_id
      return nil
    end

    # Optionaler Redirect nach erfolgreichem Move
    if redirect_after_move_enabled?
      context[:journal].class.module_eval { attr_accessor :moved_to_issue_id }
      context[:journal].moved_to_issue_id = target_issue.id
    end

    new_journal
  end
  
  private
  
  # Checks if the show user tickets setting is enabled
  # 
  # @return [Boolean] True if setting is enabled, false otherwise
  def show_user_tickets_enabled?
    Setting.plugin_redmine_move_comments['show_user_tickets'] == '1'
  end
  
  # Checks if ticket search is enabled
  # 
  # @return [Boolean] True if setting is enabled, false otherwise
  def ticket_search_enabled?
    Setting.plugin_redmine_move_comments['enable_ticket_search'] == '1'
  end
  
  # Checks if project info display is enabled
  # 
  # @return [Boolean] True if setting is enabled, false otherwise
  def project_info_enabled?
    Setting.plugin_redmine_move_comments['show_project_info'] == '1'
  end

  # Redirect nach Move aktiv?
  #
  # @return [Boolean]
  def redirect_after_move_enabled?
    Setting.plugin_redmine_move_comments['redirect_after_move'] == '1'
  end
  
  # Checks if owned tickets should be shown
  # 
  # @return [Boolean] True if setting is enabled, false otherwise
  def show_owned_tickets_enabled?
    Setting.plugin_redmine_move_comments['show_owned_tickets'] == '1'
  end
  
  # Checks if commented tickets should be shown
  # 
  # @return [Boolean] True if setting is enabled, false otherwise
  def show_commented_tickets_enabled?
    Setting.plugin_redmine_move_comments['show_commented_tickets'] == '1'
  end
  
  # Gets tickets where the user has commented or owns
  # 
  # @param user [User] The user to search tickets for
  # @param search_term [String] Optional search term to filter by subject
  # @param project_id [Integer, nil] nur Tickets dieses Projekts
  # @param exclude_issue_id [Integer, nil] das Ursprungsticket gehoert nicht in die Liste (Q26)
  # @return [Array<Hash>] Array of hashes with ticket details; nur Tickets, die der angemeldete
  #   Benutzer sehen darf (Q05 der Befundliste: vorher ohne Sichtbarkeitspruefung)
  def get_user_tickets(user, search_term = nil, project_id = nil, exclude_issue_id = nil)
    return [] unless user

    issue_ids = []

    if show_commented_tickets_enabled?
      commented_ids = Journal.joins(:issue)
                            .where(user_id: user.id, journalized_type: 'Issue')
                            .where.not(notes: [nil, ''])
                            .distinct
                            .pluck(:journalized_id)
      issue_ids.concat(commented_ids)
    end

    if show_owned_tickets_enabled?
      owned_ids = Issue.where(assigned_to_id: user.id).pluck(:id)
      issue_ids.concat(owned_ids)
    end

    return [] if issue_ids.empty?

    query = Issue.visible(User.current).joins(:project).where(id: issue_ids.uniq)
    query = query.where(project_id: project_id) if project_id.present?
    query = query.where.not(id: exclude_issue_id) if exclude_issue_id.present?

    if search_term.present?
      query = query.where("LOWER(#{Issue.table_name}.subject) LIKE LOWER(?)", "%#{search_term}%")
    end

    if project_info_enabled?
      query.limit(15)
           .order(:id)
           .pluck(:id, :subject, 'projects.name')
           .map { |id, subject, project| { id: id, subject: subject, project: project } }
    else
      query.limit(15)
           .order(:id)
           .pluck(:id, :subject)
           .map { |id, subject| { id: id, subject: subject } }
    end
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

  # Finds the target issue by ID with error handling
  #
  # Die ID wird zuerst normalisiert (Q14). Mit Benutzer (Aufruf aus einer Anfrage, Q01): das Ticket muss
  # fuer ihn sichtbar sein, er muss dort Kommentare hinzufuegen duerfen (Recht add_issue_notes im
  # Zielprojekt) und bei privater Notiz auch set_notes_private. Jeder Verstoss ergibt nil, wie bei einem
  # unbekannten Ticket (kein Hinweis darauf, ob das Ticket existiert). Dasselbe gilt, wenn das Ziel das
  # Quellticket des Journals ist (auch bei Systemaufrufen).
  # 
  # @param issue_id [String, Integer] The ID of the target issue
  # @param user [User, nil] der handelnde Benutzer oder nil (Systemaufruf ohne Rechtepruefung)
  # @param journal [Journal, nil] das zu verschiebende Journal (fuer die private Kennzeichnung)
  # @return [Issue, nil] The found issue or nil if not found/invalid/not allowed
  def find_target_issue(issue_id, user = nil, journal = nil)
    id = normalize_issue_id(issue_id)
    return nil unless id
    # Ziel gleich Quellticket: waere ein Verschieben auf der Stelle (neue Journal-ID, alter Anker bricht,
    # erneute Benachrichtigung). Wie ein unbekanntes Ziel behandeln, nichts aendert sich (Q01/Q26).
    return nil if journal && journal.journalized_type == 'Issue' && journal.journalized_id == id

    return Issue.find_by(id: id) unless user

    issue = Issue.visible(user).find_by(id: id)
    return nil unless issue && issue.notes_addable?(user)
    return nil if journal&.private_notes? && !user.allowed_to?(:set_notes_private, issue.project)

    issue
  rescue ActiveRecord::RecordNotFound, ActiveModel::RangeError, ArgumentError
    nil
  end
  
  # Moves a journal (comment) from one issue to another
  #
  # Neues Journal, Umhaengen der Anhaenge, Umhaengen der Zeilen der Nachbar-Plugins und Aufraeumen des
  # Quell-Journals laufen in EINER Transaktion (Q03): bricht ein Schritt ab, wird alles zurueckgerollt
  # und der Fehler an den Aufrufer weitergereicht (kein Teilzustand mit doppeltem Kommentar). Der Hook
  # :move_comments_after_journal_move wird erst NACH dem Commit gerufen, damit Listener nie einen
  # Zustand sehen, der noch zurueckgerollt werden kann, und keine Mail/Verarbeitung fuer einen
  # zurueckgerollten Move entsteht.
  #
  # @param source_journal [Journal] The journal to move
  # @param target_issue [Issue] The target issue to move the journal to
  # @return [Journal, nil] das neue Journal oder nil, wenn es nicht gespeichert werden konnte (Q06, Q07)
  def move_journal_to_issue(source_journal, target_issue)
    # requires_new: echte Transaktion bzw. Savepoint, auch wenn der Aufrufer bereits in einer Transaktion
    # steht (Tests mit Transaktions-Fixtures, mail_handler-Automatik)
    new_journal = Journal.transaction(requires_new: true) do
      perform_journal_move(source_journal, target_issue)
    end
    return nil unless new_journal

    # Spur des Verschiebens im Log (Q04): nur IDs, kein Kommentartext
    Rails.logger.info(
      "[MoveComments] Journal ##{source_journal.id} of issue ##{source_journal.journalized_id} moved to " \
      "issue ##{target_issue.id} as journal ##{new_journal.id} by user ##{User.current.id}"
    )

    # Notify listeners (e.g. redmine_comment_pdftopng) that a comment was
    # moved. Fires only after the transaction has been committed and attachments + their
    # JournalDetails are in place on the new journal, so listeners can safely scan it.
    Redmine::Hook.call_hook(
      :move_comments_after_journal_move,
      source_journal: source_journal,
      new_journal: new_journal,
      target_issue: target_issue
    )

    new_journal
  end

  # Die Schritte des Verschiebens; muss innerhalb der Transaktion von move_journal_to_issue laufen.
  #
  # @return [Journal, nil] das neue Journal oder nil, wenn es nicht gespeichert werden konnte
  def perform_journal_move(source_journal, target_issue)
    # Create new journal for target issue
    new_journal = Journal.new(
      journalized_id: target_issue.id,
      journalized_type: source_journal.journalized_type,
      user_id: source_journal.user_id,
      notes: source_journal.notes,
      private_notes: source_journal.private_notes,
      created_on: source_journal.created_on,
      # Wer verschoben hat (Q04): die Anzeige "bearbeitet von ..." nennt ihn; bei Systemaufrufen ohne
      # angemeldeten Benutzer bleibt das Feld leer
      updated_by_id: (User.current.logged? ? User.current.id : nil)
    )
    
    # Verschieben ist kein neuer Kommentar (Q05, Befund Q02 der Liste): keine Kern-Benachrichtigung
    # ("<Autor> hat aktualisiert") an Beobachter, Zugewiesene und Erwaehnte des Zieltickets und keine
    # Mail unter dem Namen des Originalautors. Der Autor wird weiterhin als Beobachter eingetragen,
    # wenn der Kern das fuer neue Kommentare vorsieht (add_watcher).
    new_journal.notify = false

    unless new_journal.save
      # Z. B. leere Notiz ohne Details: der Kern speichert ein solches Journal nicht (Q07). Nichts wurde
      # veraendert; nur IDs loggen, kein Kommentartext.
      Rails.logger.warn(
        "[MoveComments] Journal ##{source_journal.id} was not moved to issue ##{target_issue.id}: " \
        "new journal not saved (#{new_journal.errors.full_messages.presence&.join(', ') || 'empty note'})"
      )
      return nil
    end
    
    # Move attachments referenced by the source journal to the target issue
    # and recreate their journal details on the new journal
    attachment_details = source_journal.details.select { |d| d.property == 'attachment' }
    attachment_details.each do |detail|
      attachment_id = detail.prop_key.to_i
      attachment = Attachment.find_by(id: attachment_id)
      next unless attachment
      # Nur Anhaenge des Quelltickets umhaengen (Q03): ein Detail darf keinen fremden Anhang mitnehmen
      next unless attachment.container_type == source_journal.journalized_type &&
                  attachment.container_id == source_journal.journalized_id

      # Reassign attachment to the target issue
      attachment.container = target_issue
      # If Redmine version has journal_id tracking on Attachment, update it as well
      attachment.journal_id = new_journal.id if attachment.respond_to?(:journal_id=)
      attachment.save!

      # Recreate the journal detail on the new journal so history remains accurate
      JournalDetail.create!(
        journal: new_journal,
        property: detail.property,
        prop_key: detail.prop_key,
        value: detail.value
      )

      # Remove the attachment detail from the source journal
      detail.destroy
    end

    # Reload to reflect removed details
    source_journal.reload

    # Re-point any redmine_sendmail dispatch badges to the new journal/issue
    # before destroying the source journal, because the sendmail plugin's
    # before_destroy callback would otherwise delete them.
    if defined?(RedmineSendmailDispatch)
      RedmineSendmailDispatch
        .where(journal_id: source_journal.id)
        .update_all(
          journal_id: new_journal.id,
          issue_id:   target_issue.id,
          project_id: target_issue.project_id
        )
    end

    # Re-point the redmine_mail_handler marker row ("this comment came from
    # an e-mail", table mail_handler_journal_mails) to the new journal/issue
    # BEFORE the source journal is destroyed. The row is linked by journal_id
    # only (no FK, no dependent callback), so it would survive the destroy as
    # an orphan; moving it here keeps the marker intact regardless of whether
    # the mail_handler hook below runs. Its own hook may re-run the update
    # afterwards; update_all on zero rows is harmless. Errors must never
    # abort the move itself.
    begin
      if defined?(MailHandlerJournalMail) && MailHandlerJournalMail.table_exists?
        MailHandlerJournalMail
          .where(journal_id: source_journal.id)
          .update_all(journal_id: new_journal.id, issue_id: target_issue.id)
      end
    rescue StandardError => e
      Rails.logger.warn(
        "[MoveComments] Could not re-point mail_handler_journal_mails row " \
        "from journal ##{source_journal.id} to journal ##{new_journal.id}: " \
        "#{e.class}: #{e.message}"
      )
    end

    # Clean up source journal
    if source_journal.details.empty?
      source_journal.destroy
    else
      source_journal.update(notes: nil)
    end

    # Das Zielticket gilt jetzt als geaendert (Q04): sonst erscheint der neue Kommentar, ohne dass
    # updated_on des Tickets (Listen, Sortierung, "zuletzt aktualisiert") sich bewegt.
    target_issue.update_column(:updated_on, Time.current)

    new_journal
  end
  
  public
  
  # Renders error message if journal move failed
  # This hook is called at the bottom of journal update JavaScript responses
  # 
  # @param context [Hash] The context hash containing journal and controller
  # @return [String, nil] Rendered error JavaScript or nil if no error
  def view_journals_update_js_bottom(context = {})
    return unless context[:journal] && context[:controller]
    
    wrong_new_issue_id = context[:journal].wrong_new_issue_id
    moved_to_issue_id = (context[:journal].respond_to?(:moved_to_issue_id) ? context[:journal].moved_to_issue_id : nil)

    if wrong_new_issue_id.present?
      return context[:controller].render_to_string(
        partial: 'notes_error',
        locals: { wrong_new_issue_id: wrong_new_issue_id }
      )
    end

    # Wenn Redirect aktiviert und Ziel vorhanden, leite per JS um
    if moved_to_issue_id.present? && redirect_after_move_enabled?
      return "window.location = '/issues/#{moved_to_issue_id}';"
    end
  end
 
end
