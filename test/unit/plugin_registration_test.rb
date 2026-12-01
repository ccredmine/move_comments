require File.expand_path('../test_helper', __dir__)

# Bestandstests Registrierung, Vorgabewerte, Hook-Vertrag und Lokalisierung
# (F01, F04, F42 Vertrag, F44(b), F45). Pinnen den Stand c250e21 (Version 0.2.1).
class PluginRegistrationTest < MoveCommentsUnitTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)

  DEFAULTS = {
    'show_user_tickets' => '0',
    'enable_ticket_search' => '0',
    'show_owned_tickets' => '0',
    'show_commented_tickets' => '1',
    'show_project_info' => '0',
    'redirect_after_move' => '0'
  }.freeze

  test 'F01 Plugin ist als redmine_move_comments registriert (Name, Version, Autor, URL, Beschreibung)' do
    plugin = Redmine::Plugin.find(:redmine_move_comments)
    assert_equal 'Redmine Move Comments plugin', plugin.name
    assert_equal 'Redmine move comments plugin', plugin.description
    assert_equal '0.2.1', plugin.version
    assert_equal 'Leander Kretschmer', plugin.author
    assert_equal 'https://github.com/leanderkretschmer', plugin.author_url
    assert_equal 'https://github.com/ccredmine/move_comments', plugin.url
  end

  test 'F01 Plugin ist konfigurierbar und hat das Einstellungs-Partial' do
    plugin = Redmine::Plugin.find(:redmine_move_comments)
    assert plugin.configurable?
    assert_equal 'settings/move_comments_settings', plugin.settings[:partial]
  end

  test 'F04 Vorgabewerte der Einstellungen stehen in init.rb (alle als Zeichenketten)' do
    plugin = Redmine::Plugin.find(:redmine_move_comments)
    assert_equal DEFAULTS, plugin.settings[:default]
    assert plugin.settings[:default].values.all? { |v| %w[0 1].include?(v) }
  end

  test 'F04 Ohne gespeicherte Einstellungen wirken die Vorgabewerte' do
    Setting.where(name: 'plugin_redmine_move_comments').delete_all
    Setting.clear_cache
    assert_equal DEFAULTS, Setting.plugin_redmine_move_comments.to_h
  end

  test 'F42 Vertrag: Listener MoveCommentsHooks haengt am Hook controller_journals_edit_post' do
    listeners = Redmine::Hook.hook_listeners(:controller_journals_edit_post)
    assert(listeners.any? { |l| l.class.name == 'MoveCommentsHooks' })
    assert_kind_of Redmine::Hook::Listener, mc_listener
    assert_not_kind_of Redmine::Hook::ViewListener, mc_listener
  end

  test 'F42 Vertrag: das Plugin konsumiert genau die drei Kern-Hooks und liefert keinen eigenen Empfaenger fuer move_comments_after_journal_move' do
    listener = mc_listener
    assert listener.respond_to?(:view_journals_notes_form_after_notes)
    assert listener.respond_to?(:controller_journals_edit_post)
    assert listener.respond_to?(:view_journals_update_js_bottom)
    assert_not listener.respond_to?(:move_comments_after_journal_move)
  end

  test 'F44(b) Wurzel-Partials sind Dubletten ohne Zusatzfunktionen und werden von journals/ ueberlagert' do
    root_edit = File.read(File.join(PLUGIN_ROOT, 'app/views/_notes_edit.erb'))
    assert_includes root_edit, 'new_issue_id'
    assert_not_includes root_edit, 'ticket_search'
    assert_not_includes root_edit, 'check_issue_project'
    assert File.exist?(File.join(PLUGIN_ROOT, 'app/views/_notes_error.js.erb'))

    lookup = JournalsController.new.lookup_context
    lookup.formats = [:html]
    found = lookup.find_all('notes_edit', JournalsController._prefixes, true)
    assert found.any?
    assert_match %r{redmine_move_comments/app/views/journals/_notes_edit\.erb\z}, found.first.identifier.to_s
  end

  test 'F45 Lokalisierung: de und en haben 23 gleiche Schluessel, es und fr nur drei' do
    keys = lambda do |lang|
      data = YAML.load_file(File.join(PLUGIN_ROOT, 'config/locales', "#{lang}.yml"))
      data[lang].keys.sort
    end
    assert_equal 23, keys.call('de').size
    assert_equal keys.call('de'), keys.call('en')

    three = %w[comment_wont_be_moved label_move_to_issue wrong_issue_id]
    assert_equal three, keys.call('es')
    assert_equal three, keys.call('fr')
  end

  test 'F45 Fehlende Schluessel in es und fr fallen auf Englisch zurueck' do
    expected = ::I18n.t('label_cross_project_warning', locale: :en)
    assert_equal 'Different project', expected
    %i[es fr].each do |lang|
      assert_equal expected, ::I18n.t('label_cross_project_warning', locale: lang), "Sprache #{lang}"
    end
    # Vorhandene Schluessel bleiben in der eigenen Sprache
    assert_not_equal ::I18n.t('label_move_to_issue', locale: :en), ::I18n.t('label_move_to_issue', locale: :es)
  end

  test 'F45 Deutsche und englische Texte der Oberflaeche' do
    assert_equal 'Kommentar zu anderem Ticket verschieben', ::I18n.t('label_move_to_issue', locale: :de)
    assert_equal 'Move comment to another issue', ::I18n.t('label_move_to_issue', locale: :en)
    assert_equal 'Anderes Projekt', ::I18n.t('label_cross_project_warning', locale: :de)
    assert_equal 'Falsche Ziel-Ticket-ID angegeben', ::I18n.t('wrong_issue_id', locale: :de)
  end
end
