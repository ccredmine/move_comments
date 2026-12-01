# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Bestandstests des Gesamtablaufs ueber echte Routen mit Anmeldung (F25), der Kern-Nebenwirkungen
# beim Anlegen des neuen Journals (F35: Mails, Q05) und der fehlenden Protokollierung (F36).
class MoveJournalFlowTest < MoveCommentsIntegrationTestCase
  P = MoveCommentsTestSupport::PREFIX

  def setup
    super
    mc_grant_note_permissions
    mc_settings
  end

  test 'F25 Verschieben ueber Anmeldung und Route: Kommentar erscheint im Zielticket und verschwindet aus dem Quellticket' do
    journal = mc_journal(Issue.find(1), "#{P} Gesamtablauf")
    log_user('jsmith', 'jsmith')

    put "/journals/#{journal.id}", params: { journal: { notes: "#{P} Gesamtablauf bearbeitet" }, new_issue_id: '2' }, xhr: true
    assert_response :success

    get '/issues/2'
    assert_response :success
    assert_includes response.body, "#{P} Gesamtablauf bearbeitet"

    get '/issues/1'
    assert_response :success
    assert_not_includes response.body, "#{P} Gesamtablauf"
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'F35 Vorgabe (Altstand): Das Verschieben ueber Anmeldung und Route benachrichtigt wie ein neuer Kommentar' do
    journal = mc_journal(Issue.find(1), "#{P} Mail beim Verschieben")
    log_user('jsmith', 'jsmith')
    ActionMailer::Base.deliveries.clear

    with_settings notified_events: %w[issue_updated] do
      put "/journals/#{journal.id}", params: { journal: { notes: "#{P} Mail beim Verschieben" }, new_issue_id: '2' }, xhr: true
    end
    assert_response :success

    assert_operator ActionMailer::Base.deliveries.size, :>=, 1
    assert_equal 1, Journal.where(journalized_id: 2, journalized_type: 'Issue', notes: "#{P} Mail beim Verschieben").count
  end

  test 'Q05 F35 Mit suppress_move_notifications=1 sendet das Verschieben ueber Anmeldung und Route keine Benachrichtigung' do
    mc_settings('suppress_move_notifications' => '1')
    journal = mc_journal(Issue.find(1), "#{P} Mail beim Verschieben")
    log_user('jsmith', 'jsmith')
    ActionMailer::Base.deliveries.clear

    with_settings notified_events: %w[issue_updated] do
      put "/journals/#{journal.id}", params: { journal: { notes: "#{P} Mail beim Verschieben" }, new_issue_id: '2' }, xhr: true
    end
    assert_response :success

    assert_empty ActionMailer::Base.deliveries.map(&:subject)
    assert_equal 1, Journal.where(journalized_id: 2, journalized_type: 'Issue', notes: "#{P} Mail beim Verschieben").count
  end

  test 'F35 Ohne benachrichtigte Ereignisse (Kern-Einstellung) wird keine Mail erzeugt' do
    journal = mc_journal(Issue.find(1), "#{P} keine Mail")
    log_user('jsmith', 'jsmith')
    ActionMailer::Base.deliveries.clear

    with_settings notified_events: [] do
      put "/journals/#{journal.id}", params: { journal: { notes: "#{P} keine Mail" }, new_issue_id: '2' }, xhr: true
    end
    assert_empty ActionMailer::Base.deliveries
  end

  test 'F36 Aktivitaeten: der verschobene Kommentar erscheint im Zielprojekt, es gibt keinen Verschiebe-Eintrag' do
    journal = mc_journal(Issue.find(1), "#{P} Aktivitaet")
    log_user('jsmith', 'jsmith')
    put "/journals/#{journal.id}", params: { journal: { notes: "#{P} Aktivitaet" }, new_issue_id: '4' }, xhr: true
    assert_response :success

    get '/projects/onlinestore/activity', params: { show_issues: 1 }
    assert_response :success
    assert_includes response.body, "#{P} Aktivitaet"

    get '/projects/ecookbook/activity', params: { show_issues: 1 }
    assert_response :success
    assert_not_includes response.body, "#{P} Aktivitaet"

    assert_equal 0, Journal.where('notes LIKE ?', '%verschoben%').count
  end
end
