require File.expand_path('../test_helper', __dir__)

# Q24 (Ist-Zustand): Die Routen /move_comments_search/* sind nicht in der Routentabelle.
# init.rb ruft `RedmineApp::Application.routes.draw` waehrend des Plugin-Ladens auf; beim
# anschliessenden Neuaufbau der Routen (config/routes.rb des Kerns) werden sie verworfen.
# Es gibt im Plugin keine config/routes.rb. Die Such-Endpunkte (F10 bis F16) sind daher im
# laufenden System nicht erreichbar und die Oberflaeche bekommt 404 (siehe Browser-Test).
#
# Dieser Test wird mit der Routen-Korrektur (Teilaufgabe 2) umgekehrt.
class SearchRoutesTest < MoveCommentsIntegrationTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)

  test 'Q24 F10 F16 Die Such-Routen fehlen nach dem Laden der Anwendung in der Routentabelle (Altverhalten)' do
    # Zustand vor jedem Eingriff durch mc_ensure_search_routes (wird in test_helper beim Laden festgehalten)
    assert_equal false, MoveCommentsTestSupport::SEARCH_ROUTES_AT_LOAD
  end

  test 'Q24 Ursache: Routen stehen nur in init.rb, eine config/routes.rb gibt es nicht' do
    assert_not File.exist?(File.join(PLUGIN_ROOT, 'config/routes.rb'))
    init = File.read(File.join(PLUGIN_ROOT, 'init.rb'))
    assert_includes init, 'RedmineApp::Application.routes.draw'
    assert_includes init, "get 'move_comments_search/issues', to: 'move_comments_search#issues'"
    assert_includes init, "get 'move_comments_search/check_issue_project', to: 'move_comments_search#check_issue_project'"
  end

  test 'Q24 Der Controller selbst ist geladen (nur die Routen fehlen)' do
    assert_equal ApplicationController, MoveCommentsSearchController.superclass
    assert_equal %i[check_issue_project issues], MoveCommentsSearchController.public_instance_methods(false).sort
  end
end
