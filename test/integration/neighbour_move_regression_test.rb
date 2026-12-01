# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# P02 Regressionstest: Das Verschieben haelt die Daten der Nachbar-Plugins zusammen, auch nach den
# Fehlerkorrekturen (Transaktion Q03, notify=false Q02, Rechtepruefung Q01, gleiches Ticket).
# Seit K5b haengt der neue sendmail seine Zeilen selbst um (Listener auf move_comments_before_source_cleanup),
# seit K6a der mail_handler (alt wie neu) seine Marker-Zeile (Listener auf move_comments_after_journal_move).
# Dieser Test sichert, dass die Wirkung (F30, F31, F35) erhalten bleibt:
#   Versandprotokoll (RedmineSendmailDispatch) und Marker (MailHandlerJournalMail) zeigen nach dem Verschieben
#   auf Journal, Ticket und Projekt des NEUEN Kommentars. Ohne das jeweilige Nachbar-Plugin: skip.
class NeighbourMoveRegressionTest < MoveCommentsIntegrationTestCase
  P = MoveCommentsTestSupport::PREFIX

  def setup
    super
    mc_settings
    @source = Issue.find(1)
    @target = Issue.find(5) # anderes Projekt (3): auch project_id muss mitwandern
    User.current = User.find(2)
  end

  def need_both!
    skip 'redmine_sendmail nicht installiert' unless defined?(RedmineSendmailDispatch) && RedmineSendmailDispatch.table_exists?
    skip 'redmine_mail_handler nicht installiert' unless defined?(MailHandlerJournalMail) && MailHandlerJournalMail.table_exists?
  end

  def move!(journal, target_id = @target.id)
    mc_listener.controller_journals_edit_post(journal: journal, params: { 'new_issue_id' => target_id.to_s })
  end

  def add_dispatch(journal)
    RedmineSendmailDispatch.create!(
      issue_id: journal.journalized_id, journal_id: journal.id, project_id: journal.journalized.project_id, user_id: 2,
      recipient_email: 'empfaenger@example.test', recipient_name: 'Synthetisch',
      subject: "#{P} Betreff", status: 'sent', mode: 'to'
    )
  end

  def add_marker(journal)
    MailHandlerJournalMail.create!(
      journal_id: journal.id, issue_id: journal.journalized_id, message_id: "<mc-p02-#{journal.id}@example.test>",
      subject: "#{P} Betreff", from_address: 'absender@example.test', created_at: Time.current
    )
  end

  test 'P02 Versandprotokoll und Marker am selben Kommentar wandern gemeinsam auf Journal, Ticket und Projekt des neuen Kommentars' do
    need_both!
    notes = "#{P} beide Nachbarn"
    journal = mc_journal(@source, notes)
    dispatch = add_dispatch(journal)
    marker = add_marker(journal)

    result = move!(journal)

    new_journal = mc_moved_journals(@target, notes).first
    assert_equal new_journal, result
    if mc_sendmail_relinks?
      dispatch = RedmineSendmailDispatch.find(dispatch.id)
      assert_equal [new_journal.id, @target.id, @target.project_id],
                   [dispatch.journal_id, dispatch.issue_id, dispatch.project_id]
      assert_not_equal @source.project_id, dispatch.project_id
    else
      # Alter sendmail (Stand A): die Zeile verliert mit dem Quell-Journal die Zuordnung (before_destroy, K5b-Mischbetrieb)
      assert mc_dispatch_detached?(dispatch.id)
    end
    marker.reload
    assert_equal [new_journal.id, @target.id], [marker.journal_id, marker.issue_id]
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'P02 K6a Die Marker-Zeile des mail_handler wandert auch ohne sendmail auf Journal und Ticket des neuen Kommentars' do
    skip 'redmine_mail_handler nicht installiert' unless defined?(MailHandlerJournalMail) && MailHandlerJournalMail.table_exists?
    notes = "#{P} nur Marker"
    journal = mc_journal(@source, notes)
    marker = add_marker(journal)
    other = add_marker(mc_journal(@source, "#{P} anderer Marker"))

    move!(journal)

    new_journal = mc_moved_journals(@target, notes).first
    assert_equal [new_journal.id, @target.id], [marker.reload.journal_id, marker.issue_id]
    assert_equal @source.id, other.reload.issue_id
    assert_equal 1, MailHandlerJournalMail.where(journal_id: new_journal.id).count
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'P02 Auch wenn das Quell-Journal bestehen bleibt (weitere Details), zeigen beide Nachbar-Zeilen auf das neue Journal' do
    need_both!
    notes = "#{P} Quelle bleibt"
    journal = mc_journal(@source, notes)
    JournalDetail.create!(journal: journal, property: 'attr', prop_key: 'priority_id', old_value: '4', value: '5')
    dispatch = add_dispatch(journal)
    marker = add_marker(journal)

    move!(journal)

    new_journal = mc_moved_journals(@target, notes).first
    assert Journal.find_by(id: journal.id), 'Das Quell-Journal mit Attribut-Detail bleibt bestehen'
    assert_nil journal.reload.notes
    expected = mc_sendmail_relinks? ? new_journal.id : journal.id
    assert_equal expected, dispatch.reload.journal_id
    assert_equal new_journal.id, marker.reload.journal_id
  end

  test 'P02 Mit suppress_move_notifications=1 (notify=false, Q02) entstehen beim Verschieben weder Mails noch neue Versandprotokoll-Zeilen' do
    need_both!
    mc_settings('suppress_move_notifications' => '1')
    notes = "#{P} still"
    journal = mc_journal(@source, notes)
    add_dispatch(journal)
    add_marker(journal)
    ActionMailer::Base.deliveries.clear
    dispatches_before = RedmineSendmailDispatch.count
    markers_before = MailHandlerJournalMail.count

    move!(journal)

    assert_empty ActionMailer::Base.deliveries
    # keine neuen Zeilen (alter sendmail: die Zeile des Quell-Journals kann wegfallen)
    assert_operator RedmineSendmailDispatch.count, :<=, dispatches_before
    assert_equal dispatches_before, RedmineSendmailDispatch.count if mc_sendmail_relinks?
    assert_equal markers_before, MailHandlerJournalMail.count
  end

  test 'P02 Scheitert das Aufraeumen (Q03), bleiben beide Nachbar-Zeilen beim urspruenglichen Journal, Ticket und Projekt' do
    need_both!
    notes = "#{P} Rollback"
    journal = mc_journal(@source, notes)
    dispatch = add_dispatch(journal)
    marker = add_marker(journal)
    journal.define_singleton_method(:destroy) { raise 'simulierter Fehler beim Zerstoeren' }

    assert_raises(RuntimeError) { move!(journal) }

    dispatch = RedmineSendmailDispatch.find(dispatch.id)
    assert_equal [journal.id, @source.id, @source.project_id], [dispatch.journal_id, dispatch.issue_id, dispatch.project_id]
    marker.reload
    assert_equal [journal.id, @source.id], [marker.journal_id, marker.issue_id]
    assert_empty mc_moved_journals(@target, notes)
  end

  test 'P02 Ein abgelehntes Verschieben (gleiches Ticket, unbekanntes Ziel) laesst beide Nachbar-Zeilen unveraendert' do
    need_both!
    notes = "#{P} abgelehnt"
    journal = mc_journal(@source, notes)
    dispatch = add_dispatch(journal)
    marker = add_marker(journal)

    [@source.id, 99_999_999].each do |target_id|
      move!(journal, target_id)
      assert_equal journal.id, RedmineSendmailDispatch.find(dispatch.id).journal_id
      assert_equal [journal.id, @source.id], [marker.reload.journal_id, marker.issue_id]
    end
    assert Journal.find_by(id: journal.id)
  end
end
