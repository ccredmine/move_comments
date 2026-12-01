# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# K3: Verschiebe-Oberflaeche (Ziehen in Untertickets) auf der Ticketseite: wann sie erscheint, was die Konfiguration
# enthaelt, Schutz gegen doppelte Oberflaeche mit dem alten journal_navigator, Routen im Mischbetrieb.
class MoveCommentsDragUiTest < MoveCommentsIntegrationTestCase
  P = MoveCommentsTestSupport::PREFIX
  CSS = %r{<link[^>]+href="/assets/plugin_assets/redmine_move_comments/move_comments_drag(-[0-9a-f]+)?\.css"}
  JS = %r{<script[^>]+src="/assets/plugin_assets/redmine_move_comments/move_comments_drag(-[0-9a-f]+)?\.js"}
  BOOT = %r{<script[^>]+src="/assets/plugin_assets/redmine_move_comments/move_comments_drag_boot(-[0-9a-f]+)?\.js"}
  I18N_KEYS = %w[dragHint confirmMove moveError modeOn modeOff modeHint dockTitle dockRelease pickerTitle
                 pickerFilter pickerEmpty pickerLast].freeze

  def setup
    super
    mc_grant_note_permissions
    mc_settings('subticket_move_enabled' => '1')
    @parent = Issue.generate!(project_id: 1, subject: "#{P} Haupt")
    @child = Issue.generate!(project_id: 1, subject: "#{P} Unter eins", parent_issue_id: @parent.id)
    @grandchild = Issue.generate!(project_id: 1, subject: "#{P} Enkel", parent_issue_id: @child.id)
    mc_journal(@parent, "#{P} Kommentar")
    log_user('jsmith', 'jsmith')
  end

  # Seite abrufen, als gaebe es die alte Oberflaeche von journal_navigator nicht. Ist journal_navigator (alt) im
  # Testlauf installiert, verdraengt dessen comment_move.js sonst die eigene Oberflaeche; der Schutz selbst wird
  # unten gesondert getestet.
  def get_page(path, **opts)
    RedmineMoveComments::DragUi.stub(:legacy_ui?, false) { get path, **opts }
  end

  # Konfiguration aus dem Datenelement der Seite (nil, wenn es fehlt)
  def page_config
    node = css_select('#mc-drag-config').first
    node && ActiveSupport::JSON.decode(node['data-mc-drag-config'])
  end

  def assert_no_drag_ui
    assert_nil page_config
    assert_no_match CSS, response.body
    assert_no_match JS, response.body
    assert_no_match BOOT, response.body
  end

  # ---- wann die Oberflaeche erscheint ---------------------------------------------------------

  test 'K3 Ticketseite mit Untertickets und aktiver Funktion: Datenelement, Stylesheet und beide Skripte' do
    get_page "/issues/#{@parent.id}"
    assert_response :success
    assert_match CSS, response.body
    assert_match JS, response.body
    assert_match BOOT, response.body
    # JN-F83: media="all", sonst (Rails-Vorgabe "screen") griffe die Druckregel nie
    assert_select 'link[href*="move_comments_drag"][media="all"]'
    node = css_select('#mc-drag-config').first
    assert node, 'Datenelement fehlt'
    assert node['hidden'], 'Datenelement ist versteckt'
    # Skripte stehen im Seitenende, nach dem Datenelement (Reihenfolge: Daten, dann Skript, dann Start)
    assert_operator response.body.index('id="mc-drag-config"'), :<, response.body.index(JS)
    assert_operator response.body.index(JS), :<, response.body.index(BOOT)
  end

  test 'K3 Die Konfiguration enthaelt Route, Ziele (Baumreihenfolge, auch Enkel) und alle zwoelf Beschriftungen' do
    get_page "/issues/#{@parent.id}"
    config = page_config
    assert_equal true, config['enabled']
    assert_equal '/journal_navigator/move_comment', config['moveUrl']
    assert_equal [@child.id, @grandchild.id], config['targets'].map { |t| t['id'] }
    assert_equal "#{@child.tracker.name} ##{@child.id}: #{P} Unter eins", config['targets'].first['label']
    assert_equal I18N_KEYS.sort, config['i18n'].keys.sort
    assert(config['i18n'].values.all? { |text| text.to_s.strip.present? })
    assert_includes config['i18n']['confirmMove'], '%{target}'
    assert_includes config['i18n']['dockRelease'], '%{target}'
  end

  test 'K3 Beschriftungen folgen der Sprache des Benutzers' do
    User.find(2).update_column(:language, 'de')
    get_page "/issues/#{@parent.id}"
    assert_equal 'Kommentare verschieben', page_config['i18n']['modeOn']
    User.find(2).update_column(:language, 'fr')
    get_page "/issues/#{@parent.id}"
    assert_equal 'Déplacer les commentaires', page_config['i18n']['modeOn']
  end

  test 'K3 Keine Daten im Inline-Skript: die Seite enthaelt keinen eigenen Inline-Skript-Block mit der Konfiguration' do
    get_page "/issues/#{@parent.id}"
    label = page_config['targets'].first['label']
    css_select('script:not([src])').each do |script|
      assert_not_includes script.text, 'mc-drag', 'Inline-Skript mit Daten des Plugins'
      assert_not_includes script.text, label, 'Zielliste steht im Inline-Skript'
      assert_not_includes script.text, 'move_comments_drag'
    end
  end

  test 'K3 Unterpfad (SCRIPT_NAME): die Adresse des Endpunkts traegt das Praefix' do
    get_page "/issues/#{@parent.id}", env: { 'SCRIPT_NAME' => '/redmine' }
    assert_response :success
    assert_equal '/redmine/journal_navigator/move_comment', page_config['moveUrl']
  end

  test 'K3 Funktion aus (eigener Wert 0, auch bei altem Wert 1): keine Oberflaeche' do
    mc_settings('subticket_move_enabled' => '0')
    RedmineMoveComments::Settings.stub(:legacy_raw, { 'subticket_move_enabled' => '1' }) do
      get_page "/issues/#{@parent.id}"
    end
    assert_response :success
    assert_no_drag_ui
  end

  test 'K3 Rueckfall: ohne eigenen Wert zeigt der Wert 1 von journal_navigator die Oberflaeche' do
    mc_settings
    RedmineMoveComments::Settings.stub(:legacy_raw, { 'subticket_move_enabled' => '1' }) do
      get_page "/issues/#{@parent.id}"
    end
    assert page_config
    mc_settings
    RedmineMoveComments::Settings.stub(:legacy_raw, {}) do
      get_page "/issues/#{@parent.id}"
    end
    assert_no_drag_ui
  end

  test 'K3 Ticket ohne Untertickets: keine Oberflaeche' do
    get_page "/issues/#{@grandchild.id}"
    assert_response :success
    assert_no_drag_ui
  end

  test 'K3 Nur fuer den Benutzer sichtbare Untertickets zaehlen' do
    other = Issue.generate!(project_id: 1, subject: "#{P} Allein")
    private_child = Issue.generate!(project_id: 1, subject: "#{P} privat", parent_issue_id: other.id, is_private: true)
    mc_journal(other, "#{P} Kommentar allein")
    post '/logout'
    log_user('dlopper', 'foo') # kein Verantwortlicher, kein Autor: sieht das private Unterticket nicht
    get_page "/issues/#{other.id}"
    assert_response :success
    assert_no_drag_ui
    assert_equal true, private_child.is_private
  end

  test 'K3 Nicht angemeldet: keine Oberflaeche' do
    post '/logout'
    get_page "/issues/#{@parent.id}"
    assert_response :success
    assert_no_drag_ui
  end

  test 'K3 Andere Seiten (Ticketliste, Projektseite): keine Oberflaeche' do
    ['/issues', '/projects/ecookbook', "/issues/#{@parent.id}/edit"].each do |path|
      get_page path
      assert_response :success, path
      assert_no_drag_ui
    end
  end

  # ---- Schutz gegen doppelte Oberflaeche (alter journal_navigator) -----------------------------

  test 'K3 Schutz: bringt journal_navigator noch comment_move.js mit, zeigt move_comments keine eigene Oberflaeche' do
    RedmineMoveComments::DragUi.stub(:legacy_ui?, true) { get "/issues/#{@parent.id}" }
    assert_response :success
    assert_no_drag_ui
  end

  test 'K3 Schutz: ohne alte Oberflaeche (neuer oder fehlender journal_navigator) zeigt move_comments sie' do
    RedmineMoveComments::DragUi.stub(:legacy_ui?, false) { get "/issues/#{@parent.id}" }
    assert page_config
    assert_match JS, response.body
  end

  test 'K3 Die Skripte haengen nicht an einem Seitenkopf anderer Seiten (Assets nur dort, wo gebraucht)' do
    get_page '/projects/ecookbook'
    assert_no_match CSS, response.body
    assert_no_match JS, response.body
  end

  # ---- Routen im Mischbetrieb --------------------------------------------------------------------

  test 'K3 Route: POST /journal_navigator/move_comment ist registriert, der Name ist eindeutig' do
    names = Rails.application.routes.named_routes.names
    assert_includes names, :move_comments_drag_move_comment
    route = Rails.application.routes.recognize_path('/journal_navigator/move_comment', method: :post)
    expected = names.include?(:journal_navigator_move_comment) ? 'journal_navigator_move' : 'move_comments_drag'
    # Mit der eigenen Route des alten journal_navigator gewinnt diese (Plugins laden alphabetisch, erste Route zaehlt);
    # ohne sie bedient move_comments den Pfad.
    assert_equal expected, route[:controller]
    assert_equal 'move_comment', route[:action]
  end

  test 'K3 Route: GET auf den Pfad ist nicht erlaubt (nur POST)' do
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path('/journal_navigator/move_comment', method: :get)
    end
  end

  test 'K3 Mischbetrieb: ueber den Pfad laesst sich verschieben, egal welcher Controller ihn bedient' do
    journal = Journal.where(journalized_id: @parent.id).order(:id).last
    with_legacy_setting('1') do
      post '/journal_navigator/move_comment', params: { journal_id: journal.id, target_issue_id: @child.id },
                                              headers: { 'Accept' => 'application/json' }
    end
    assert_response :success
    assert_equal true, ActiveSupport::JSON.decode(response.body)['ok']
    assert_equal 1, mc_moved_journals(@child, "#{P} Kommentar").size
  end

  private

  # Der alte JN-Controller liest seine eigene Einstellung; im Test wird sie (nur hier) gesetzt und danach zurueckgegeben.
  def with_legacy_setting(value)
    return yield unless Setting.respond_to?(:plugin_redmine_journal_navigator)

    before = Setting.plugin_redmine_journal_navigator
    Setting.plugin_redmine_journal_navigator = before.to_h.merge('subticket_move_enabled' => value)
    Setting.clear_cache
    yield
  ensure
    if Setting.respond_to?(:plugin_redmine_journal_navigator=) && !before.nil?
      Setting.plugin_redmine_journal_navigator = before
      Setting.clear_cache
    end
  end
end
