# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Q09: Redmine unter einem Unterpfad (relative_url_root, hier SCRIPT_NAME=/redmine). Adressen der Such-Endpunkte im
# Formular und die Weiterleitung nach dem Verschieben tragen das Praefix. Im Funktionstest greift SCRIPT_NAME nicht
# (die URL-Optionen des Controllers sind dort leer); deshalb laufen diese Tests ueber den Rack-Stapel.
class RelativeUrlRootTest < MoveCommentsIntegrationTestCase
  P = MoveCommentsTestSupport::PREFIX
  ROOT = { 'SCRIPT_NAME' => '/redmine' }.freeze

  def setup
    super
    mc_grant_note_permissions
    mc_settings('enable_ticket_search' => '1')
    log_user('jsmith', 'jsmith')
  end

  test 'Q09 Formular: Adressen der Such-Endpunkte tragen das Praefix des Unterpfads' do
    journal = mc_journal(Issue.find(1), "#{P} Unterpfad Formular")
    get "/journals/#{journal.id}/edit", xhr: true, env: ROOT
    assert_response :success
    html = mc_unescape_js(response.body)
    assert_includes html, 'data-mc-check-url="/redmine/move_comments_search/check_issue_project"'
    assert_includes html, 'data-mc-search-url="/redmine/move_comments_search/issues"'
  end

  test 'Q09 Ohne Unterpfad bleiben die Adressen wie bisher' do
    journal = mc_journal(Issue.find(1), "#{P} ohne Unterpfad")
    get "/journals/#{journal.id}/edit", xhr: true
    html = mc_unescape_js(response.body)
    assert_includes html, 'data-mc-check-url="/move_comments_search/check_issue_project"'
  end

  test 'Q09 F37 Weiterleitung nach dem Verschieben fuehrt auf /redmine/issues/<id>' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(Issue.find(1), "#{P} Unterpfad Weiterleitung")
    put "/journals/#{journal.id}", params: { journal: { notes: "#{P} Unterpfad Weiterleitung" }, new_issue_id: '2' },
                                   xhr: true, env: ROOT
    assert_response :success
    assert_includes response.body, 'window.location = "/redmine/issues/2";'
  end
end
