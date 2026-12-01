# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Bestandstests Registrierung, Vorgabewerte, Hook-Vertrag und Lokalisierung
# (F01, F04, F42 Vertrag, F44(b), F45). Pinnen den Stand c250e21 (die Version kommt aus RedmineMoveComments::VERSION).
class PluginRegistrationTest < MoveCommentsUnitTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)

  DEFAULTS = {
    'show_user_tickets'      => '0',
    'enable_ticket_search'   => '0',
    'show_owned_tickets'     => '0',
    'show_commented_tickets' => '1',
    'show_project_info'      => '0',
    'redirect_after_move'    => '0',
    'suppress_move_notifications' => '0',
    'require_private_note_permission_on_move' => '0'
  }.freeze

  test 'F01 Plugin ist als redmine_move_comments registriert (Name, Version, Autor, URL, Beschreibung)' do
    plugin = Redmine::Plugin.find(:redmine_move_comments)
    assert_equal 'Redmine Move Comments plugin', plugin.name
    assert_equal 'Redmine move comments plugin', plugin.description
    assert_equal RedmineMoveComments::VERSION, plugin.version
    assert_equal 'Leander Kretschmer', plugin.author
    assert_equal 'https://github.com/leanderkretschmer', plugin.author_url
    assert_equal 'https://github.com/ccredmine/move_comments', plugin.url
  end

  test 'F01 Plugin ist konfigurierbar und hat das Einstellungs-Partial' do
    plugin = Redmine::Plugin.find(:redmine_move_comments)
    assert plugin.configurable?
    assert_equal 'settings/move_comments_settings', plugin.settings[:partial]
  end

  test 'F04 Vorgabewerte der Einstellungen stehen in Settings::DEFAULTS und in der Registrierung (Zeichenketten)' do
    plugin = Redmine::Plugin.find(:redmine_move_comments)
    assert_equal DEFAULTS, plugin.settings[:default]
    assert(plugin.settings[:default].values.all? { |v| %w[0 1].include?(v) })
  end

  test 'F04 Ohne gespeicherte Einstellungen wirken die Vorgabewerte' do
    Setting.where(name: 'plugin_redmine_move_comments').delete_all
    Setting.clear_cache
    assert_equal DEFAULTS, Setting.plugin_redmine_move_comments.to_h
  end

  test 'F42 Vertrag: Listener MoveCommentsHooks haengt am Hook controller_journals_edit_post' do
    listeners = Redmine::Hook.hook_listeners(:controller_journals_edit_post)
    assert(listeners.any? { |l| l.instance_of?(::MoveCommentsHooks) })
    assert_kind_of Redmine::Hook::Listener, mc_listener
    assert_not_kind_of Redmine::Hook::ViewListener, mc_listener
  end

  test 'F42 Vertrag: drei Kern-Hooks werden konsumiert, kein eigener Empfaenger fuer move_comments_after_journal_move' do
    listener = mc_listener
    assert listener.respond_to?(:view_journals_notes_form_after_notes)
    assert listener.respond_to?(:controller_journals_edit_post)
    assert listener.respond_to?(:view_journals_update_js_bottom)
    assert_not listener.respond_to?(:move_comments_after_journal_move)
  end

  # F44(b) (Wurzel-Partials als Dubletten) ist mit Q19 entfallen: siehe test/unit/view_files_test.rb

  test 'Q21 F45 Lokalisierung: alle vier Sprachen haben dieselben 51 Schluessel (Paritaet), keine Luecken mehr' do
    keys = lambda do |lang|
      data = YAML.load_file(File.join(PLUGIN_ROOT, 'config/locales', "#{lang}.yml"))
      data[lang].keys.sort
    end
    assert_equal 51, keys.call('de').size
    %w[en es fr].each { |lang| assert_equal keys.call('de'), keys.call(lang), "Schluessel in #{lang}" }
    # Auch alle weiteren mitgelieferten Sprachdateien (falls spaeter hinzugefuegt) muessen vollstaendig sein
    Dir[File.join(PLUGIN_ROOT, 'config/locales/*.yml')].each do |f|
      lang = File.basename(f, '.yml')
      assert_equal keys.call('de'), keys.call(lang), "Schluessel in #{lang}"
    end
  end

  test 'Q21 Die Platzhalter %{...} stimmen in allen Sprachen ueberein, kein Wert ist leer' do
    de = YAML.load_file(File.join(PLUGIN_ROOT, 'config/locales/de.yml'))['de']
    Dir[File.join(PLUGIN_ROOT, 'config/locales/*.yml')].each do |f|
      lang = File.basename(f, '.yml')
      data = YAML.load_file(f)[lang]
      de.each do |key, text|
        assert data[key].to_s.strip.present?, "#{lang}.#{key} ist leer"
        assert_equal text.scan(/%\{(\w+)\}/).flatten.sort, data[key].scan(/%\{(\w+)\}/).flatten.sort, "Platzhalter in #{lang}.#{key}"
      end
    end
  end

  test 'Q21 es und fr liefern eigene Texte statt Englisch (kein Rueckfall mehr)' do
    keys = %w[label_mc_cross_project_warning button_mc_confirm_move text_mc_click_to_select_ticket label_mc_settings]
    [:es, :fr].each do |lang|
      keys.each do |key|
        assert_not_equal ::I18n.t(key, locale: :en), ::I18n.t(key, locale: lang), "#{lang}.#{key}"
      end
    end
    assert_equal 'Autre projet', ::I18n.t('label_mc_cross_project_warning', locale: :fr)
    assert_equal 'Otro proyecto', ::I18n.t('label_mc_cross_project_warning', locale: :es)
  end

  test 'Q21 Der Platzhalter des ID-Feldes und die Meldungstexte kommen aus der Uebersetzung (mit Plugin-Praefix)' do
    assert_equal 'ID...', ::I18n.t('placeholder_mc_issue_id', locale: :de)
    assert_equal 'Falsche Ziel-Ticket-ID angegeben', ::I18n.t('text_mc_wrong_issue_id', locale: :de)
    assert_equal 'Wrong target issue ID specified', ::I18n.t('text_mc_wrong_issue_id', locale: :en)
    # die frueheren Schluessel ohne Praefix existieren nicht mehr (Kollisionsgefahr mit fremden Plugins)
    assert_equal 'translation missing', ::I18n.t('wrong_issue_id', locale: :en, default: 'translation missing')
    assert_equal 'translation missing', ::I18n.t('comment_wont_be_moved', locale: :en, default: 'translation missing')
  end

  test 'F45 Deutsche und englische Texte der Oberflaeche' do
    assert_equal 'Kommentar zu anderem Ticket verschieben', ::I18n.t('label_mc_move_to_issue', locale: :de)
    assert_equal 'Move comment to another issue', ::I18n.t('label_mc_move_to_issue', locale: :en)
    assert_equal 'Anderes Projekt', ::I18n.t('label_mc_cross_project_warning', locale: :de)
    assert_equal 'Falsche Ziel-Ticket-ID angegeben', ::I18n.t('text_mc_wrong_issue_id', locale: :de)
  end
end
