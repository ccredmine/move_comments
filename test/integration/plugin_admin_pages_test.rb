# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Bestandstests der Administrationsseiten: Plugin-Liste (F01), Einstellungsseite (F02)
# und Speichern der Einstellungen (F03).
class PluginAdminPagesTest < MoveCommentsIntegrationTestCase
  SETTINGS_PATH = '/settings/plugin/redmine_move_comments'
  ORDER = %w[show_user_tickets enable_ticket_search redirect_after_move
             show_owned_tickets show_commented_tickets show_project_info suppress_move_notifications
             require_private_note_permission_on_move
             subticket_move_enabled].freeze

  test 'F01 Administration > Plugins zeigt Name, Beschreibung, Version, Autor, URL und Konfigurieren-Link' do
    log_user('admin', 'admin')
    get '/admin/plugins'
    assert_response :success

    row = css_select('tr#plugin-redmine_move_comments').first
    assert row, 'Zeile des Plugins fehlt'
    text = row.text
    assert_includes text, 'Redmine Move Comments plugin'
    assert_includes text, 'Redmine move comments plugin'
    assert_includes text, RedmineMoveComments::VERSION
    assert_includes text, 'Leander Kretschmer'
    assert_select row, 'a[href=?]', 'https://github.com/leanderkretschmer'
    assert_select row, 'a[href=?]', 'https://github.com/ccredmine/move_comments'
    assert_select row, 'a[href=?]', SETTINGS_PATH
  end

  test 'F02 Einstellungsseite: Feldsatz mit neun Checkboxen in fester Reihenfolge samt Infotext' do
    log_user('admin', 'admin')
    mc_settings('show_user_tickets' => '1', 'show_project_info' => '1')
    get SETTINGS_PATH
    assert_response :success

    # Design-Standard E1: nur Felder im Rahmen des Kerns, kein eigenes fieldset
    assert_select 'fieldset', false
    assert_select 'div.box.tabular.settings'
    boxes = css_select('div.box.tabular.settings input[type=checkbox][name^="settings["]')
    assert_equal(ORDER.map { |k| "settings[#{k}]" }, boxes.map { |b| b['name'] })
    assert_equal(['1'] * 9, boxes.map { |b| b['value'] })

    checked = boxes.select { |b| b['checked'] }.map { |b| b['name'] }
    # K3: subticket_move_enabled ist hier nicht gesetzt; angezeigt wird der Rueckfall (journal_navigator, sonst aus)
    legacy_on = RedmineMoveComments::Settings.subticket_move_enabled?
    expected = %w[settings[show_user_tickets] settings[show_commented_tickets] settings[show_project_info]]
    expected << 'settings[subticket_move_enabled]' if legacy_on
    assert_equal expected.sort, checked.sort

    labels = css_select('div.box.tabular.settings p label')
    assert_equal ['Show user tickets', 'Enable ticket search', 'Redirect after move', 'Show owned tickets',
                  'Show commented tickets', 'Show project information', 'Suppress notifications when moving',
                  'Private note needs permission in target project',
                  'Enable moving by drag and drop to sub-tickets'], labels.map(&:text)
    # Design-Standard F1: jedes label gehoert per for/id zu seinem Feld
    assert_equal(boxes.map { |b| b['id'] }, labels.map { |l| l['for'] })
    assert_equal 9, css_select('div.box.tabular.settings p em.info').size
    assert_empty css_select('div.box.tabular.settings [style]'), 'Design-Standard X1: keine Inline-Styles'
  end

  test 'F02 Die Einstellungsseite ist nur fuer Administratoren erreichbar (403)' do
    log_user('jsmith', 'jsmith')
    get SETTINGS_PATH
    assert_response :forbidden
  end

  test 'N1 F02 Bestandsinstallation ohne gespeicherten Schluessel show_commented_tickets: Kontrollkaestchen ist nicht angehakt' do
    log_user('admin', 'admin')
    Setting.plugin_redmine_move_comments = { 'show_user_tickets' => '1' }
    Setting.clear_cache
    get SETTINGS_PATH
    assert_response :success
    assert_select 'input[type=checkbox][name="settings[show_commented_tickets]"]:not([checked])'
    assert_select 'input[type=checkbox][name="settings[show_user_tickets]"][checked]'
  end

  test 'F03 Speichern legt angehakte Optionen als 1 ab, nicht angehakte fehlen im Hash' do
    log_user('admin', 'admin')
    post SETTINGS_PATH, params: { settings: { show_user_tickets: '1', enable_ticket_search: '1', redirect_after_move: '1' } }
    assert_redirected_to SETTINGS_PATH
    follow_redirect!
    assert_select '#flash_notice', text: /Successful update/

    saved = Setting.plugin_redmine_move_comments.to_h
    assert_equal({ 'show_user_tickets' => '1', 'enable_ticket_search' => '1', 'redirect_after_move' => '1' }, saved)
    # Nicht angehakte Optionen fehlen; die Vorgabe '1' fuer show_commented_tickets greift nicht mehr
    assert_nil saved['show_commented_tickets']
  end

  test 'F03 Speichern ohne jeden Haken legt einen leeren Hash ab (Vorgabewerte greifen nicht mehr)' do
    log_user('admin', 'admin')
    post SETTINGS_PATH
    assert_redirected_to SETTINGS_PATH
    Setting.clear_cache
    assert_equal({}, Setting.plugin_redmine_move_comments.to_h)
  end

  test 'F03 Gespeicherte Werte wirken im Plugin nur bei exakt 1' do
    log_user('admin', 'admin')
    post SETTINGS_PATH, params: { settings: { enable_ticket_search: '1', show_user_tickets: 'yes' } }
    Setting.clear_cache
    settings = Setting.plugin_redmine_move_comments
    assert_equal '1', settings['enable_ticket_search']
    assert_not_equal '1', settings['show_user_tickets']
  end

  test 'F03 Nicht-Administratoren koennen die Einstellungen nicht speichern (403)' do
    mc_settings
    log_user('jsmith', 'jsmith')
    post SETTINGS_PATH, params: { settings: { show_user_tickets: '1' } }
    assert_response :forbidden
    Setting.clear_cache
    assert_equal '0', Setting.plugin_redmine_move_comments['show_user_tickets']
  end
end
