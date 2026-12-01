# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Q10/Q24 (behoben): Die Routen /move_comments_search/* stehen in config/routes.rb des Plugins und sind
# nach dem Laden der Anwendung in der Routentabelle. Vorher standen sie in init.rb in einem eigenen
# `RedmineApp::Application.routes.draw` und gingen beim Neuaufbau der Routen verloren (404 fuer Suche und
# Projektpruefung). Die Such-Endpunkte (F10 bis F16) sind damit im laufenden System erreichbar.
class SearchRoutesTest < MoveCommentsIntegrationTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)

  test 'Q24 F10 F15 Die Such-Routen sind in der Routentabelle (ohne Hilfsroutinen des Tests)' do
    route = Rails.application.routes.recognize_path('/move_comments_search/issues', method: :get)
    assert_equal({ controller: 'move_comments_search', action: 'issues' }, route.slice(:controller, :action))
    route = Rails.application.routes.recognize_path('/move_comments_search/check_issue_project', method: :get)
    assert_equal({ controller: 'move_comments_search', action: 'check_issue_project' }, route.slice(:controller, :action))
  end

  test 'Q10 Die Routen sind benannt und nur per GET erreichbar' do
    assert_equal '/move_comments_search/issues', Rails.application.routes.url_helpers.move_comments_search_issues_path
    assert_equal '/move_comments_search/check_issue_project?issue_id=5',
                 Rails.application.routes.url_helpers.move_comments_search_check_issue_project_path(issue_id: 5)
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path('/move_comments_search/issues', method: :post)
    end
  end

  test 'Q10 Die Routen stehen in config/routes.rb, init.rb hat kein eigenes routes.draw mehr' do
    routes = File.read(File.join(PLUGIN_ROOT, 'config/routes.rb'))
    assert_includes routes, "get 'move_comments_search/issues'"
    assert_includes routes, "get 'move_comments_search/check_issue_project'"
    # nur Kommentare duerfen "routes.draw" erwaehnen: kein verschachteltes draw in der Plugin-Routendatei
    assert_not_includes routes.lines.reject { |l| l.strip.start_with?('#') }.join, 'routes.draw'
    init = File.read(File.join(PLUGIN_ROOT, 'init.rb'))
    assert_not_includes init.lines.reject { |l| l.strip.start_with?('#') }.join, 'routes.draw'
  end

  test 'Q24 Der Controller antwortet ueber die echte Route: JSON fuer Angemeldete, Umleitung zur Anmeldung ohne Sitzung' do
    get '/move_comments_search/issues', params: { term: '1' }, headers: { 'Accept' => 'application/json' }
    assert_response :forbidden # ohne Anmeldung (JSON): require_login (siehe F14)

    log_user('jsmith', 'jsmith')
    get '/move_comments_search/issues', params: { term: '1' }, headers: { 'Accept' => 'application/json' }
    assert_response :success
    assert_equal 'application/json', response.media_type
    assert_equal([1], ActiveSupport::JSON.decode(response.body).map { |h| h['id'] })

    get '/move_comments_search/check_issue_project', params: { issue_id: '1' }, headers: { 'Accept' => 'application/json' }
    assert_response :success
    assert_equal 1, ActiveSupport::JSON.decode(response.body)['issue_id']

    get '/move_comments_search/check_issue_project', params: { issue_id: '99999999' }, headers: { 'Accept' => 'application/json' }
    assert_response :not_found
  end

  test 'Q24 Der Controller ist geladen' do
    assert_equal ApplicationController, MoveCommentsSearchController.superclass
    assert_equal [:check_issue_project, :issues], MoveCommentsSearchController.public_instance_methods(false).sort
  end
end
