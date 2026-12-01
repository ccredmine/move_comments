# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# K5b, Mischbetrieb: Mit altem sendmail (ohne Listener auf move_comments_before_source_cleanup) schreibt
# move_comments vor dem Aufraeumen eine Logwarnung; das Verschieben selbst laeuft weiter. Mit neuem sendmail oder
# ohne Zeilen oder ohne sendmail gibt es keine Warnung. Tests mit echtem Nachbarn pruefen jeweils das Sollverhalten
# des installierten Stands (F30, P02); die Stub-Tests laufen in jeder Kombination.
class SendmailCleanupWarningTest < MoveCommentsIntegrationTestCase
  P = MoveCommentsTestSupport::PREFIX
  CHECK = RedmineMoveComments::SendmailCheck

  def setup
    super
    mc_settings
    @source = Issue.find(1)
    @target = Issue.find(5)
    User.current = User.find(2)
  end

  def need_sendmail!
    skip 'redmine_sendmail nicht installiert' unless defined?(RedmineSendmailDispatch) && RedmineSendmailDispatch.table_exists?
  end

  def move!(journal)
    mc_listener.controller_journals_edit_post(journal: journal, params: { 'new_issue_id' => @target.id.to_s })
  end

  def add_dispatch(journal)
    RedmineSendmailDispatch.create!(
      issue_id: journal.journalized_id, journal_id: journal.id, project_id: journal.journalized.project_id, user_id: 2,
      recipient_email: 'empfaenger@example.test', subject: "#{P} Betreff", status: 'sent', mode: 'to'
    )
  end

  def capture_warnings
    lines = []
    Rails.logger.stub(:warn, ->(line) { lines << line }) { yield }
    lines.grep(/\A#{Regexp.escape(RedmineMoveComments::LOG_PREFIX)} .*redmine_sendmail dispatch row/)
  end

  test 'K5b Mit dem installierten sendmail: Warnung genau dann, wenn er keinen Listener hat und Zeilen existieren' do
    need_sendmail!
    notes = "#{P} Warnung je Stand"
    journal = mc_journal(@source, notes)
    add_dispatch(journal)

    lines = capture_warnings { move!(journal) }

    new_journal = mc_moved_journals(@target, notes).first
    assert new_journal, 'Das Verschieben darf durch die Warnung nie abbrechen'
    assert_nil Journal.find_by(id: journal.id)
    if mc_sendmail_relinks?
      assert_empty lines
    else
      assert_equal 1, lines.size
      assert_includes lines.first, "1 redmine_sendmail dispatch row(s) of journal ##{journal.id}"
      assert_includes lines.first, "journal ##{new_journal.id}"
      assert_includes lines.first, 'move_comments_before_source_cleanup'
      assert_not_includes lines.first, notes
      assert_not_includes lines.first, 'example.test'
    end
  end

  test 'K5b Ohne Zeilen am Quell-Journal keine Warnung, auch ohne Listener' do
    need_sendmail!
    notes = "#{P} keine Zeilen"
    journal = mc_journal(@source, notes)

    lines = CHECK.stub(:listener_registered?, false) { capture_warnings { move!(journal) } }

    assert_empty lines
    assert_equal 1, mc_moved_journals(@target, notes).size
  end

  test 'K5b Ohne Listener (Stub, altes sendmail) und mit Zeilen: genau eine Warnung, Zeilen anderer Journale zaehlen nicht' do
    need_sendmail!
    notes = "#{P} Stub ohne Listener"
    journal = mc_journal(@source, notes)
    other = mc_journal(@source, "#{P} anderer")
    2.times { add_dispatch(journal) }
    add_dispatch(other)

    lines = CHECK.stub(:listener_registered?, false) { capture_warnings { move!(journal) } }

    assert_equal 1, lines.size
    assert_includes lines.first, "2 redmine_sendmail dispatch row(s) of journal ##{journal.id}"
    assert_equal 1, mc_moved_journals(@target, notes).size
  end

  test 'K5b Mit Listener (Stub, neues sendmail) keine Warnung' do
    need_sendmail!
    journal = mc_journal(@source, "#{P} Stub mit Listener")
    add_dispatch(journal)

    lines = CHECK.stub(:listener_registered?, true) { capture_warnings { move!(journal) } }

    assert_empty lines
  end

  test 'K5b Ein Fehler der Pruefung wird nur protokolliert, das Verschieben laeuft weiter' do
    need_sendmail!
    notes = "#{P} Pruefung scheitert"
    journal = mc_journal(@source, notes)
    add_dispatch(journal)
    warnings = []

    CHECK.stub(:listener_registered?, false) do
      RedmineSendmailDispatch.stub(:where, ->(*) { raise StandardError, 'simuliert' }) do
        Rails.logger.stub(:warn, ->(line) { warnings << line }) { move!(journal) }
      end
    end

    assert_equal 1, mc_moved_journals(@target, notes).size
    assert(warnings.any? { |line| line.include?("sendmail check failed for journal ##{journal.id}: StandardError: simuliert") })
  end

  test 'K5b Ohne redmine_sendmail (Konstante verborgen) gibt es keine Warnung und kein Fehler' do
    notes = "#{P} ohne sendmail"
    journal = mc_journal(@source, notes)
    saved = Object.const_defined?(:RedmineSendmailDispatch, false) ? Object.const_get(:RedmineSendmailDispatch) : nil
    Object.send(:remove_const, :RedmineSendmailDispatch) if saved
    begin
      assert_not defined?(RedmineSendmailDispatch)
      lines = capture_warnings { move!(journal) }
      assert_empty lines
    ensure
      Object.const_set(:RedmineSendmailDispatch, saved) if saved
    end
    assert_equal 1, mc_moved_journals(@target, notes).size
  end

  test 'K5b listener_registered? erkennt den Listener des neuen sendmail am Klassennamen' do
    registered = Redmine::Hook.hook_listeners(:move_comments_before_source_cleanup).any? { |l| l.class.name == CHECK::LISTENER_CLASS_NAME }
    assert_equal registered, CHECK.listener_registered?
    assert_equal mc_sendmail_relinks?, CHECK.listener_registered? if defined?(RedmineSendmail)
  end
end
