# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)
require 'tmpdir'

# K5a (Befund Q62/L02): Der ALTE redmine_mail_handler rendert issues/_mail_handler_info und braucht die Datei
# aus einem anderen Plugin. Der Kompat-Pfad app/views_compat wird nur eingehaengt, wenn der installierte
# mail_handler das Partial nicht selbst mitbringt. Die Tests stubben das Plugin-Register und die Ansichtspfade,
# sie veraendern keine globalen Pfade.
class MailHandlerCompatTest < MoveCommentsUnitTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)
  COMPAT = RedmineMoveComments::MailHandlerCompat
  FakePlugin = Struct.new(:directory)

  def with_plugin_dir(with_partial:)
    Dir.mktmpdir('mc-compat') do |dir|
      if with_partial
        FileUtils.mkdir_p(File.join(dir, 'app/views/issues'))
        File.write(File.join(dir, 'app/views/issues/_mail_handler_info.html.erb'), '')
      end
      yield FakePlugin.new(dir)
    end
  end

  def capture_warnings(&)
    lines = []
    Rails.logger.stub(:warn, ->(line) { lines << line }, &)
    lines
  end

  test 'K5a Das Partial liegt nicht mehr in move_comments, die Kompat-Fassung liegt im eigenen Ordner' do
    assert_not File.exist?(File.join(PLUGIN_ROOT, 'app/views/issues/_mail_handler_info.html.erb'))
    assert File.exist?(File.join(PLUGIN_ROOT, 'app/views_compat/issues/_mail_handler_info.html.erb'))
    assert_equal File.join(PLUGIN_ROOT, 'app/views_compat'), COMPAT::VIEW_PATH
  end

  test 'K5a needed?: ohne installierten mail_handler nicht' do
    Redmine::Plugin.stub(:find, ->(_id) { raise Redmine::PluginNotFound, 'redmine_mail_handler' }) do
      assert_not COMPAT.needed?
      assert_not COMPAT.apply
    end
  end

  test 'K5a needed?: neuer mail_handler mit eigenem Partial nicht, alter ohne Partial schon' do
    with_plugin_dir(with_partial: true) do |plugin|
      Redmine::Plugin.stub(:find, ->(_id) { plugin }) { assert_not COMPAT.needed? }
    end
    with_plugin_dir(with_partial: false) do |plugin|
      Redmine::Plugin.stub(:find, ->(_id) { plugin }) { assert COMPAT.needed? }
    end
  end

  test 'K5a apply: alter mail_handler haengt den Kompat-Pfad einmal an und warnt mit Praefix' do
    appended = []
    with_plugin_dir(with_partial: false) do |plugin|
      Redmine::Plugin.stub(:find, ->(_id) { plugin }) do
        COMPAT.stub(:active?, false) do
          ActionController::Base.stub(:append_view_path, ->(path) { appended << path }) do
            lines = capture_warnings { assert COMPAT.apply }
            assert_equal [COMPAT::VIEW_PATH], appended
            assert_equal 1, lines.size
            assert lines.first.start_with?("#{RedmineMoveComments::LOG_PREFIX} redmine_mail_handler without its own")
          end
        end
      end
    end
  end

  test 'K5a apply: ist der Pfad schon aktiv (Code-Reload), wird er nicht noch einmal angehaengt und nichts gewarnt' do
    appended = []
    with_plugin_dir(with_partial: false) do |plugin|
      Redmine::Plugin.stub(:find, ->(_id) { plugin }) do
        COMPAT.stub(:active?, true) do
          ActionController::Base.stub(:append_view_path, ->(path) { appended << path }) do
            lines = capture_warnings { assert COMPAT.apply }
            assert_empty appended
            assert_empty lines
          end
        end
      end
    end
  end

  test 'K5a apply: neuer mail_handler oder keiner veraendert die Ansichtspfade nicht' do
    appended = []
    with_plugin_dir(with_partial: true) do |plugin|
      Redmine::Plugin.stub(:find, ->(_id) { plugin }) do
        ActionController::Base.stub(:append_view_path, ->(path) { appended << path }) do
          assert_not COMPAT.apply
        end
      end
    end
    assert_empty appended
  end

  test 'K5a Der Listener faengt Fehler beim Einrichten ab und protokolliert sie' do
    listener = Redmine::Hook.hook_listeners(:after_plugins_loaded).find do |l|
      l.instance_of?(RedmineMoveComments::Hooks::PluginsLoadedHook)
    end
    assert listener, 'PluginsLoadedHook ist nicht angemeldet'
    errors = []
    Rails.logger.stub(:error, ->(line) { errors << line }) do
      COMPAT.stub(:apply, -> { raise 'simuliert' }) { listener.after_plugins_loaded }
    end
    assert_equal 1, errors.size
    assert_includes errors.first, 'compatibility partial not set up: RuntimeError: simuliert'
  end
end
