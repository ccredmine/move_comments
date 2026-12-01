# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Bestandstests mit den Nachbar-Plugins redmine_sendmail und redmine_mail_handler
# (F30, F31, F32 und F44(a)). Ohne das jeweilige Nachbar-Plugin werden die Tests uebersprungen
# (skip); im Lauf mit `--with redmine_sendmail,redmine_mail_handler` laufen sie ohne skip.
class NeighbourPluginsTest < MoveCommentsIntegrationTestCase
  P = MoveCommentsTestSupport::PREFIX

  def setup
    super
    mc_settings
    @source = Issue.find(1)
    @target = Issue.find(5) # Projekt 3: so aendert sich auch die project_id der Umhaengung
    User.current = User.find(2)
  end

  def need_sendmail!
    skip 'redmine_sendmail nicht installiert' unless defined?(RedmineSendmailDispatch) && RedmineSendmailDispatch.table_exists?
  end

  def need_mail_handler!
    skip 'redmine_mail_handler nicht installiert' unless defined?(MailHandlerJournalMail) && MailHandlerJournalMail.table_exists?
  end

  def move!(journal, target)
    mc_listener.controller_journals_edit_post(journal: journal, params: { 'new_issue_id' => target.id.to_s })
  end

  def capture_log
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  # ---- F30: Sendmail-Versandprotokoll ------------------------------------------------------

  test 'F30 Versandprotokoll wird auf das neue Journal, das Zielticket und dessen Projekt umgehaengt' do
    need_sendmail!
    notes = "#{P} Versandplakette"
    journal = mc_journal(@source, notes)
    dispatch = RedmineSendmailDispatch.create!(
      issue_id: @source.id, journal_id: journal.id, project_id: @source.project_id, user_id: 2,
      recipient_email: 'empfaenger@example.test', recipient_name: 'Synthetisch',
      subject: "#{P} Betreff", status: 'sent', mode: 'to'
    )

    move!(journal, @target)

    new_journal = mc_moved_journals(@target, notes).first
    unless mc_sendmail_relinks?
      # Alter sendmail (Stand A, K5b-Mischbetrieb): relinkt nicht, die Zeile verliert mit dem Quell-Journal die
      # Zuordnung zum Kommentar (before_destroy). move_comments warnt dazu im Log (siehe K5b-Warnungstests).
      assert mc_dispatch_detached?(dispatch.id)
      assert_nil Journal.find_by(id: journal.id)
      return
    end

    dispatch = RedmineSendmailDispatch.find(dispatch.id) # nicht vom before_destroy des Nachbarn geloescht
    assert_equal new_journal.id, dispatch.journal_id
    assert_equal @target.id, dispatch.issue_id
    assert_equal @target.project_id, dispatch.project_id
    assert_not_equal @source.project_id, dispatch.project_id
    assert_equal 'empfaenger@example.test', dispatch.recipient_email
    assert_equal "#{P} Betreff", dispatch.subject
    assert_equal 'sent', dispatch.status
    assert_equal 2, dispatch.user_id
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'F30 Bleibt das Quell-Journal bestehen (Details uebrig), haengt der neue sendmail die Zeilen um, der alte laesst sie liegen' do
    need_sendmail!
    notes = "#{P} Plakette, Quelle bleibt"
    journal = mc_journal(@source, notes)
    JournalDetail.create!(journal: journal, property: 'attr', prop_key: 'priority_id', old_value: '4', value: '5')
    dispatch = RedmineSendmailDispatch.create!(
      issue_id: @source.id, journal_id: journal.id, project_id: @source.project_id, user_id: 2,
      recipient_email: 'empfaenger@example.test', subject: "#{P} Betreff", status: 'sent', mode: 'to'
    )

    move!(journal, @target)

    new_journal = mc_moved_journals(@target, notes).first
    dispatch.reload
    if mc_sendmail_relinks?
      assert_equal [new_journal.id, @target.id, @target.project_id], [dispatch.journal_id, dispatch.issue_id, dispatch.project_id]
    else
      assert_equal [journal.id, @source.id, @source.project_id], [dispatch.journal_id, dispatch.issue_id, dispatch.project_id]
    end
  end

  test 'F30 Das Umhaengen betrifft nur Zeilen des verschobenen Journals' do
    need_sendmail!
    notes = "#{P} nur eine Plakette"
    journal = mc_journal(@source, notes)
    other = mc_journal(@source, "#{P} anderer Kommentar")
    attrs = { issue_id: @source.id, project_id: @source.project_id, user_id: 2, recipient_email: 'x@example.test',
              subject: "#{P} S", status: 'sent', mode: 'to' }
    RedmineSendmailDispatch.create!(attrs.merge(journal_id: journal.id))
    untouched = RedmineSendmailDispatch.create!(attrs.merge(journal_id: other.id))

    move!(journal, @target)

    untouched.reload
    assert_equal other.id, untouched.journal_id
    assert_equal @source.id, untouched.issue_id
  end

  # ---- F31: mail_handler-Markerzeile --------------------------------------------------------

  test 'F31 Die Markerzeile aus mail_handler_journal_mails wird auf das neue Journal und Zielticket umgehaengt' do
    need_mail_handler!
    notes = "#{P} aus einer Mail"
    journal = mc_journal(@source, notes)
    row = MailHandlerJournalMail.create!(
      journal_id: journal.id, issue_id: @source.id, message_id: '<mc-test@example.test>',
      subject: "#{P} Betreff", from_address: 'absender@example.test', created_at: Time.current
    )

    move!(journal, @target)

    new_journal = mc_moved_journals(@target, notes).first
    row.reload
    assert_equal new_journal.id, row.journal_id
    assert_equal @target.id, row.issue_id
    assert_equal '<mc-test@example.test>', row.message_id
    assert_equal 'absender@example.test', row.from_address
    assert_equal 1, MailHandlerJournalMail.where(journal_id: new_journal.id).count
    assert_equal 0, MailHandlerJournalMail.where(journal_id: journal.id).count
  end

  test 'F31 Ein Fehler beim Umhaengen der Markerzeile im Listener des mail_handler bricht das Verschieben nicht ab (K6a)' do
    need_mail_handler!
    notes = "#{P} Fehler beim Umhaengen"
    journal = mc_journal(@source, notes)
    old_id = journal.id

    log = capture_log do
      MailHandlerJournalMail.stub(:where, ->(*_args, **_kw) { raise StandardError, 'simulierter Fehler' }) do
        move!(journal, @target)
      end
    end

    new_journal = mc_moved_journals(@target, notes).first
    assert new_journal, 'Das Verschieben muss trotz des Fehlers weiterlaufen'
    assert_nil Journal.find_by(id: old_id)
    # Das Umhaengen macht seit K6a der mail_handler selbst (Hook move_comments_after_journal_move); sein Listener
    # faengt den Fehler ab und protokolliert ihn.
    assert_includes log, '[MailHandler] Konnte Kommentar-Verschiebung nicht protokollieren: simulierter Fehler'
  end

  # ---- F32: Folge-Hook mit mail_handler -------------------------------------------------------

  test 'F32 mail_handler protokolliert den Verschiebevorgang ueber den Folge-Hook' do
    need_mail_handler!
    notes = "#{P} protokolliert"
    journal = mc_journal(@source, notes, user: User.find(3))

    move!(journal, @target)

    new_journal = mc_moved_journals(@target, notes).first
    record = MailHandlerCommentMove.find_by(new_journal_id: new_journal.id)
    assert record, 'mail_handler hat den Verschiebevorgang nicht protokolliert'
    assert_equal 3, record.journal_user_id
    assert_equal @source.id, record.source_issue_id
    assert_equal @target.id, record.target_issue_id
    assert_equal 2, record.moved_by_id
    assert_equal false, record.automated
  end

  test 'F32 Der Folge-Hook wird auch mit Nachbar-Plugin genau einmal ausgeloest (Aufzeichner)' do
    need_mail_handler!
    journal = mc_journal(@source, "#{P} einmal")
    move!(journal, @target)
    assert_equal 1, MoveCommentsTestRecorder.calls.size
  end

  # ---- F44(a) / K5a: Partial issues/_mail_handler_info gehoert jetzt dem mail_handler ------------------------

  def mail_handler_partial?
    plugin = Redmine::Plugin.find(:redmine_mail_handler)
    File.exist?(File.join(plugin.directory.to_s, 'app/views/issues/_mail_handler_info.html.erb'))
  end

  test 'F44(a) Ticketseite antwortet mit 200: neuer mail_handler mit eigenem Partial ohne Kompat-Pfad, alter mit Kompat-Pfad' do
    need_mail_handler!
    log_user('jsmith', 'jsmith')
    get '/issues/1'
    assert_response :success
    assert_includes response.body, '<div class="hidden"></div>'
    # Das Plugin selbst bringt das Partial nicht mehr mit (K5a); der Kompat-Pfad greift nur beim alten mail_handler.
    assert_not File.exist?(File.join(File.expand_path('../..', __dir__), 'app/views/issues/_mail_handler_info.html.erb'))
    assert_equal !mail_handler_partial?, RedmineMoveComments::MailHandlerCompat.active?,
                 'Kompat-Pfad darf nur aktiv sein, wenn der mail_handler das Partial nicht selbst mitbringt'
  end

  test 'F44(a) Ohne mail_handler antwortet die Ticketseite mit 200 und der Kompat-Pfad ist nicht aktiv' do
    skip 'redmine_mail_handler ist installiert' if Redmine::Plugin.installed?(:redmine_mail_handler)
    log_user('jsmith', 'jsmith')
    get '/issues/1'
    assert_response :success
    assert_not RedmineMoveComments::MailHandlerCompat.active?
  end
end
