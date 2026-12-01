# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# K3: Endpunkt POST /journal_navigator/move_comment (Vertrag 6), jetzt von move_comments (MoveCommentsDragController).
# Uebernommen aus journal_navigator: Zweige, Statuscodes und JSON des alten Controllers. Jeder Zweig hat einen Test.
class MoveCommentsDragControllerTest < MoveCommentsFunctionalTestCase
  P = MoveCommentsTestSupport::PREFIX

  def setup
    super
    @request.session[:user_id] = 2
    @request.headers['Accept'] = 'application/json'
    mc_grant_note_permissions
    mc_settings('subticket_move_enabled' => '1')
    @parent = Issue.generate!(project_id: 1, subject: "#{P} Haupt")
    @child = Issue.generate!(project_id: 1, subject: "#{P} Unter", parent_issue_id: @parent.id)
    @journal = mc_journal(@parent, "#{P} zu verschieben")
  end

  def json
    ActiveSupport::JSON.decode(response.body)
  end

  def move(journal_id: @journal.id, target: @child.id)
    post :move_comment, params: { journal_id: journal_id, target_issue_id: target }
  end

  def assert_error(status, text)
    assert_response status
    assert_equal 'application/json', response.media_type
    assert_equal false, json['ok']
    assert_equal text, json['error']
  end

  def assert_nothing_moved
    assert Journal.exists?(@journal.id)
    assert_empty mc_moved_journals(@child, @journal.notes)
  end

  # ---- Zweige in der Reihenfolge des Controllers --------------------------------------------

  test 'K3 Zweig 403: Funktion ausgeschaltet (eigener Wert 0 gilt auch bei altem Wert 1)' do
    mc_settings('subticket_move_enabled' => '0')
    RedmineMoveComments::Settings.stub(:legacy_raw, { 'subticket_move_enabled' => '1' }) { move }
    assert_error :forbidden, 'This feature is disabled.'
    assert_nothing_moved
  end

  test 'K3 Zweig 403: Funktion ohne eigenen Wert und ohne journal_navigator ist aus' do
    mc_settings
    RedmineMoveComments::Settings.stub(:legacy_raw, {}) { move }
    assert_error :forbidden, 'This feature is disabled.'
  end

  test 'K3 Rueckfall: ohne eigenen Wert gilt der Wert von journal_navigator (1 = an)' do
    mc_settings
    RedmineMoveComments::Settings.stub(:legacy_raw, { 'subticket_move_enabled' => '1' }) { move }
    assert_response :success
    assert_equal true, json['ok']
    assert_equal 1, mc_moved_journals(@child, @journal.notes).size
  end

  test 'K3 Zweig 404: Kommentar nicht gefunden' do
    move(journal_id: 999_999)
    assert_error :not_found, 'Comment not found.'
  end

  test 'K3 Zweig 422: Kommentar gehoert nicht zu einem Ticket' do
    @journal.update_column(:journalized_type, 'Project')
    move
    assert_error :unprocessable_entity, 'The comment does not belong to a ticket.'
  end

  test 'K3 Zweig 403: ohne Recht auf den Kommentar (Entwickler darf nur eigene Kommentare)' do
    @request.session[:user_id] = 3
    move
    assert_error :forbidden, 'No permission.'
    assert_nothing_moved
  end

  test 'K3 Zweig 403: Quellticket nicht sichtbar' do
    @request.session[:user_id] = 4 # rhill: kein Mitglied von Projekt 1; das Projekt wird nicht oeffentlich
    Project.find(1).update_column(:is_public, false)
    move
    assert_error :forbidden, 'No permission.'
  end

  test 'K3 Zweig 404: Zielticket nicht gefunden (unbekannt oder ohne Angabe)' do
    move(target: 999_999)
    assert_error :not_found, 'Target ticket not found.'
    move(target: '')
    assert_error :not_found, 'Target ticket not found.'
    assert_nothing_moved
  end

  test 'K3 Zweig 422: Ziel ist kein Unterticket (Geschwister, fremdes Ticket, Ticket selbst)' do
    sibling = Issue.generate!(project_id: 1, subject: "#{P} Geschwister", parent_issue_id: @parent.id)
    other = Issue.generate!(project_id: 1, subject: "#{P} Fremd")
    grandchild = Issue.generate!(project_id: 1, subject: "#{P} Enkel", parent_issue_id: @child.id)
    [other.id, @parent.id].each do |target|
      move(target: target)
      assert_error :unprocessable_entity, 'The target ticket is not a sub-ticket of this ticket.'
    end
    assert_empty mc_moved_journals(sibling, @journal.notes)
    # Ein Unterticket tieferer Stufe (Enkel) zaehlt als Nachkomme und ist erlaubt (descendants)
    move(target: grandchild.id)
    assert_response :success
    assert_equal 1, mc_moved_journals(grandchild, @journal.notes).size
  end

  test 'K3 Zweig 422: der Hook lehnt das Ziel ab (wrong_new_issue_id), nichts wird verschoben' do
    # Ein Kommentar ohne Notiz und ohne Anhang (nur Feldaenderung) kann nicht verschoben werden (Q07).
    journal = Journal.new(journalized: @parent, user: User.find(2), notes: '')
    journal.details << JournalDetail.new(property: 'attr', prop_key: 'priority_id', old_value: '4', value: '5')
    journal.save!
    move(journal_id: journal.id)
    assert_error :unprocessable_entity, "Ticket ##{@child.id} could not be used."
    assert Journal.exists?(journal.id)
  end

  test 'K3 Zweig 500: unerwarteter Fehler, Antwort enthaelt den Fehlertext und das Log den Fehler' do
    logged = []
    RedmineMoveComments.stub(:log, ->(level, text) { logged << [level, text] }) do
      Redmine::Hook.stub(:call_hook, ->(*) { raise 'simulierter Fehler' }) { move }
    end
    assert_error :internal_server_error, 'Failed to move: simulierter Fehler'
    assert(logged.any? { |level, text| level == :error && text.include?('simulierter Fehler') })
  end

  test 'K3 Erfolg 200: JSON mit ok, journal_id und target_issue_id; Kommentar steht im Unterticket' do
    move
    assert_response :success
    assert_equal 'application/json', response.media_type
    assert_equal({ 'ok' => true, 'journal_id' => @journal.id, 'target_issue_id' => @child.id }, json)
    assert_equal 1, mc_moved_journals(@child, @journal.notes).size
    assert_not Journal.exists?(@journal.id)
  end

  # ---- Anmeldung und Hook-Kontext -------------------------------------------------------------

  test 'K3 Anmeldung noetig (require_login): ohne Anmeldung antwortet Redmine einer JSON-Anfrage mit 403, nichts passiert' do
    @request.session[:user_id] = nil
    move
    assert_response :forbidden
    assert_nothing_moved
  end

  test 'K3 Ohne gueltiges CSRF-Token (JN-F79): 422 aus dem Kern (kein 500), nichts wird verschoben' do
    protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    begin
      move
    ensure
      ActionController::Base.allow_forgery_protection = protection
    end
    assert_response :unprocessable_entity
    assert_nothing_moved
  end

  test 'K3 Der Hook controller_journals_edit_post bekommt controller, request, project, journal und params' do
    seen = []
    Redmine::Hook.stub(:call_hook, ->(name, context) { seen << [name, context] }) { move }
    assert_equal 1, seen.size
    name, context = seen.first
    assert_equal :controller_journals_edit_post, name
    assert_same @controller, context[:controller]
    assert_same @request, context[:request]
    assert_equal @parent.project, context[:project]
    assert_equal @journal, context[:journal]
    assert_equal({ 'new_issue_id' => @child.id.to_s }, context[:params])
    # Der Hook wurde nur ersetzt, der Kommentar bleibt also, wo er war (Antwort 200, weil nichts abgelehnt wurde)
    assert_response :success
  end

  test 'K3 Rechte am Ziel (Q01) gelten auch ueber diesen Endpunkt: ohne add_issue_notes im Zielprojekt 422' do
    Role.find(1).remove_permission!(:add_issue_notes)
    move
    # Der Hook (mit request im Kontext) lehnt ab; das Journal bleibt (Kommentar nicht verloren)
    assert_response :unprocessable_entity
    assert Journal.exists?(@journal.id)
    assert_empty mc_moved_journals(@child, @journal.notes)
  end
end
