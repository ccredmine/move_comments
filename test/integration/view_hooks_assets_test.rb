# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Q12: Stil und Skript des Plugins liegen unter assets/ und werden ueber MoveCommentsViewHooks
# (view_layouts_base_html_head) nur auf Ticketseiten eingebunden. Die Verhaltenspruefung steht in test/browser.
class ViewHooksAssetsTest < MoveCommentsIntegrationTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)
  CSS = %r{<link[^>]+href="/assets/plugin_assets/redmine_move_comments/move_comments(-[0-9a-f]+)?\.css"}
  JS = %r{<script[^>]+src="/assets/plugin_assets/redmine_move_comments/move_comments(-[0-9a-f]+)?\.js"}

  def setup
    super
    mc_grant_note_permissions
    log_user('jsmith', 'jsmith')
  end

  test 'Q12 Die Ticketseite bindet Stylesheet und Skript des Plugins ein' do
    get '/issues/1'
    assert_response :success
    assert_match CSS, response.body
    assert_match JS, response.body
  end

  test 'Q12 Auf Seiten ausserhalb der Tickets (Projektliste, Startseite) werden die Assets nicht geladen' do
    ['/projects', '/my/page', '/projects/ecookbook'].each do |path|
      get path
      assert_response :success, path
      assert_no_match CSS, response.body, path
      assert_no_match JS, response.body, path
    end
  end

  test 'Q12 Die Asset-Dateien liegen im Plugin und enthalten kein ERB' do
    css = File.join(PLUGIN_ROOT, 'assets/stylesheets/move_comments.css')
    js = File.join(PLUGIN_ROOT, 'assets/javascripts/move_comments.js')
    assert File.file?(css)
    assert File.file?(js)
    assert_not_includes File.read(js), '<%'
  end

  test 'Q12 Das Formular-Partial enthaelt kein Inline-Skript und keinen Inline-Style mehr' do
    source = File.read(File.join(PLUGIN_ROOT, 'app/views/journals/_notes_edit.erb'))
    assert_no_match(/<script/i, source)
    assert_no_match(/style\s*=/i, source)
    assert_no_match(/\bon(click|mouseover|mouseout)\s*=/i, source)
  end

  test 'Q25 Die Trefferliste ist per CSS unter dem Suchfeld verankert und liegt ausserhalb des Textflusses' do
    css = File.read(File.join(PLUGIN_ROOT, 'assets/stylesheets/move_comments.css'))
    anchor = css[/\.mc-autocomplete \{[^}]*\}/]
    assert anchor, 'Regel .mc-autocomplete fehlt'
    assert_match(/position:\s*absolute/, anchor)
    assert_match(/top:\s*100%/, anchor)
    assert_match(/z-index:\s*\d{1,2};/, anchor, 'massvoller z-index (zweistellig statt 9999)')
    assert_match(/\.mc-search-wrap \{[^}]*position:\s*relative/, css)
  end

  test 'Q12 Die Hook-Klassen sind getrennt: MoveCommentsHooks bleibt, MoveCommentsViewHooks kommt hinzu' do
    assert_equal Redmine::Hook::Listener, MoveCommentsHooks.superclass
    assert_equal Redmine::Hook::ViewListener, MoveCommentsViewHooks.superclass
    assert_not MoveCommentsHooks.method_defined?(:view_layouts_base_html_head)
    assert MoveCommentsViewHooks.method_defined?(:view_layouts_base_html_head)
  end
end
