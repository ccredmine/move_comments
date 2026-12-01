require File.expand_path('../test_helper', __dir__)

# Bestandstests der Such-Endpunkte (F10 bis F16). Die Routen fehlen im Altcode in der
# Routentabelle (Q24, siehe test/integration/search_routes_test.rb); die Tests stellen sie
# ueber mc_ensure_search_routes bereit, damit die Controller-Aktionen pruefbar sind.
class MoveCommentsSearchControllerTest < MoveCommentsFunctionalTestCase
  P = MoveCommentsTestSupport::PREFIX

  def setup
    super
    mc_ensure_search_routes # Q24: wird mit der Routen-Korrektur entfernt
    @request.session[:user_id] = 2
    @request.headers['Accept'] = 'application/json'
  end

  def json
    ActiveSupport::JSON.decode(response.body)
  end

  def create_issue(subject, project_id: 1)
    Issue.generate!(project_id: project_id, subject: "#{P} #{subject}")
  end

  # ---- F10 ------------------------------------------------------------------------------

  test 'F10 Ohne term, mit leerem term und mit Leerzeichen liefert die Suche eine leere Liste' do
    [{}, { term: '' }, { term: '   ' }].each do |params|
      get :issues, params: params
      assert_response :success
      assert_equal 'application/json', response.media_type
      assert_equal [], json, params.inspect
    end
  end

  # ---- F11 ------------------------------------------------------------------------------

  test 'F11 Reine Ziffern oder #Ziffern suchen nur nach der Ticket-ID' do
    get :issues, params: { term: '2' }
    assert_equal [2], json.map { |h| h['id'] }

    get :issues, params: { term: '#2' }
    assert_equal [2], json.map { |h| h['id'] }

    get :issues, params: { term: ' 3 ' }
    assert_equal [3], json.map { |h| h['id'] }
  end

  test 'F11 Eine Zahl wird nie im Betreff gesucht (Betreff 2024 wird bei term=2024 nicht gefunden)' do
    issue = Issue.generate!(project_id: 1, subject: "#{P} 2024")
    get :issues, params: { term: '2024' }
    assert_equal [], json
    get :issues, params: { term: issue.id.to_s }
    assert_equal [issue.id], json.map { |h| h['id'] }
  end

  test 'F11 Unbekannte ID liefert eine leere Liste' do
    get :issues, params: { term: '99999999' }
    assert_equal [], json
  end

  # ---- F12 ------------------------------------------------------------------------------

  test 'F12 Textsuche im Betreff: Teilstring, Gross-/Kleinschreibung egal' do
    issue = create_issue('Suche Alpha Betreff')
    get :issues, params: { term: 'suche alpha' }
    assert_equal [issue.id], json.map { |h| h['id'] }
    get :issues, params: { term: 'ALPHA BETR' }
    assert_equal [issue.id], json.map { |h| h['id'] }
  end

  test 'F12 Mischformen wie 12a und #abc gelten als Text, Platzhalter % und _ werden nicht maskiert' do
    a = create_issue('Muster 12a Eintrag')
    get :issues, params: { term: '12a' }
    assert_equal [a.id], json.map { |h| h['id'] }

    b = create_issue('Hash #abc Eintrag')
    get :issues, params: { term: '#abc' }
    assert_equal [b.id], json.map { |h| h['id'] }

    c = create_issue('Platzhalter Test')
    get :issues, params: { term: 'Platzhalter_Test' } # _ wirkt als ein beliebiges Zeichen
    assert_equal [c.id], json.map { |h| h['id'] }
    get :issues, params: { term: 'Platzhalter%Test' } # % wirkt als beliebige Zeichenfolge
    assert_equal [c.id], json.map { |h| h['id'] }
  end

  test 'F12 Anfuehrungszeichen im Suchtext sind kein SQL (Bind-Parameter)' do
    get :issues, params: { term: "x' OR '1'='1" }
    assert_response :success
    assert_equal [], json
  end

  # ---- F13 ------------------------------------------------------------------------------

  test 'F13 Trefferfelder id, subject und project' do
    issue = create_issue('Felder')
    get :issues, params: { term: 'Felder' }
    assert_equal [{ 'id' => issue.id, 'subject' => "#{P} Felder", 'project' => 'eCookbook' }], json
  end

  test 'F13 Nur fuer den Benutzer sichtbare Tickets (dlopper sieht Projekt 2 nicht)' do
    get :issues, params: { term: 'Issue on project 2' }
    assert_equal [4], json.map { |h| h['id'] }

    @request.session[:user_id] = 3
    get :issues, params: { term: 'Issue on project 2' }
    assert_equal [], json
  end

  test 'F13 project_id begrenzt exakt auf ein Projekt (ohne Unterprojekte), sonst alle sichtbaren Projekte' do
    a = create_issue('Projektfilter', project_id: 1)
    b = create_issue('Projektfilter', project_id: 3) # Unterprojekt von 1
    get :issues, params: { term: 'Projektfilter' }
    assert_equal [a.id, b.id], json.map { |h| h['id'] }
    get :issues, params: { term: 'Projektfilter', project_id: 1 }
    assert_equal [a.id], json.map { |h| h['id'] }
    get :issues, params: { term: 'Projektfilter', project_id: 3 }
    assert_equal [b.id], json.map { |h| h['id'] }
  end

  test 'F13 Hoechstens 15 Treffer, aufsteigend nach ID, ohne Paging' do
    ids = Array.new(17) { |i| create_issue("Menge #{i}").id }
    get :issues, params: { term: 'Menge' }
    assert_equal 15, json.size
    assert_equal ids.first(15), json.map { |h| h['id'] }
  end

  # ---- F14 ------------------------------------------------------------------------------

  test 'F14 Ohne Anmeldung: HTML wird auf /login umgeleitet, JSON liefert 403, XHR 401 (beide Endpunkte)' do
    @request.session[:user_id] = nil

    @request.headers['Accept'] = 'text/html'
    get :issues, params: { term: '2' }
    assert_response :redirect
    assert_match %r{/login\?back_url=}, response.location

    @request.headers['Accept'] = 'application/json'
    get :issues, params: { term: '2' }
    assert_response :forbidden
    assert response.body.blank?

    get :check_issue_project, params: { issue_id: '2' }
    assert_response :forbidden

    @request.headers['Accept'] = 'text/html'
    get :check_issue_project, params: { issue_id: '2' }, xhr: true
    assert_response :unauthorized
  end

  test 'F14 Kein Zugang per API-Schluessel (keine accept_api_auth-Deklaration)' do
    @request.session[:user_id] = nil
    with_settings rest_api_enabled: '1' do
      @request.headers['Accept'] = 'application/json'
      get :issues, params: { term: '2', key: User.find(2).api_key }
      assert_response :forbidden
    end
  end

  # ---- F15 ------------------------------------------------------------------------------

  test 'F15 Pruefung eines sichtbaren Tickets liefert Projekt und Betreff' do
    get :check_issue_project, params: { issue_id: '4' }
    assert_response :success
    assert_equal({ 'project_id' => 2, 'project_name' => 'OnlineStore', 'issue_id' => 4,
                   'subject' => 'Issue on project 2' }, json)
  end

  test 'F15 issue_id wird gekuerzt und per to_i gelesen (12abc ergibt Ticket 12)' do
    get :check_issue_project, params: { issue_id: ' 12abc ' }
    assert_response :success
    assert_equal 12, json['issue_id']
    get :check_issue_project, params: { issue_id: ' 2 ' }
    assert_equal 2, json['issue_id']
  end

  # ---- F16 ------------------------------------------------------------------------------

  test 'F16 Fehlende, leere, nicht numerische, unbekannte und unsichtbare IDs ergeben 404 not_found' do
    [{}, { issue_id: '' }, { issue_id: 'abc' }, { issue_id: '#5' }, { issue_id: '99999999' }].each do |params|
      get :check_issue_project, params: params
      assert_response :not_found, params.inspect
      assert_equal({ 'error' => 'not_found' }, json)
    end

    @request.session[:user_id] = 3 # sieht Ticket 4 (privates Projekt 2) nicht
    get :check_issue_project, params: { issue_id: '4' }
    assert_response :not_found
    assert_equal({ 'error' => 'not_found' }, json)
  end
end
