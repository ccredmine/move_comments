# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)
require 'tmpdir'
require 'fileutils'

# K3: Schutz gegen doppelte Oberflaeche (DragUi) und Bedingungen der Konfiguration (DragConfig).
class DragUiTest < MoveCommentsUnitTestCase
  P = MoveCommentsTestSupport::PREFIX
  PluginStub = Struct.new(:directory)

  def with_legacy_plugin(dir)
    Redmine::Plugin.stub(:installed?, ->(id) { id == :redmine_journal_navigator }) do
      Redmine::Plugin.stub(:find, ->(_id) { PluginStub.new(dir) }) { yield }
    end
  end

  test 'K3 DragUi: altes journal_navigator (Plugin und comment_move.js vorhanden) gilt als alte Oberflaeche' do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, 'assets/javascripts'))
      File.write(File.join(dir, 'assets/javascripts/comment_move.js'), '// alt')
      with_legacy_plugin(dir) { assert RedmineMoveComments::DragUi.legacy_ui? }
    end
  end

  test 'K3 DragUi: journal_navigator ohne comment_move.js (neuer Stand) ist keine alte Oberflaeche' do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, 'assets/javascripts'))
      File.write(File.join(dir, 'assets/javascripts/journal_collapse.js'), '// neu')
      with_legacy_plugin(dir) { assert_not RedmineMoveComments::DragUi.legacy_ui? }
    end
  end

  test 'K3 DragUi: ohne installiertes journal_navigator keine alte Oberflaeche, auch bei einer Datei am Pfad' do
    Redmine::Plugin.stub(:installed?, false) { assert_not RedmineMoveComments::DragUi.legacy_ui? }
  end

  test 'K3 DragUi: Fehler bei der Pruefung ergeben keine alte Oberflaeche (Seite bleibt heil)' do
    Redmine::Plugin.stub(:installed?, ->(*) { raise StandardError, 'simuliert' }) do
      assert_not RedmineMoveComments::DragUi.legacy_ui?
    end
  end

  test 'K3 DragUi: bei alter Oberflaeche steht eine Warnung im Log, sonst nicht' do
    logged = []
    RedmineMoveComments.stub(:log, ->(level, text) { logged << [level, text] }) do
      RedmineMoveComments::DragUi.stub(:legacy_ui?, true) { assert RedmineMoveComments::DragUi.warn_if_legacy }
      RedmineMoveComments::DragUi.stub(:legacy_ui?, false) { assert_not RedmineMoveComments::DragUi.warn_if_legacy }
    end
    assert_equal 1, logged.size
    assert_equal :warn, logged.first.first
    assert_includes logged.first.last, 'comment_move.js'
  end

  test 'K3 DragUi: der Start-Hook (after_plugins_loaded) ruft die Warnung' do
    called = false
    RedmineMoveComments::DragUi.stub(:warn_if_legacy, -> { called = true }) do
      RedmineMoveComments::MailHandlerCompat.stub(:apply, nil) do
        RedmineMoveComments::Hooks::PluginsLoadedHook.instance.after_plugins_loaded
      end
    end
    assert called
  end

  # ---- DragConfig ---------------------------------------------------------------------------------

  def make_issues
    parent = Issue.generate!(project_id: 1, subject: "#{P} Haupt")
    child = Issue.generate!(project_id: 1, subject: "#{P} Unter", parent_issue_id: parent.id)
    [parent.reload, child]
  end

  test 'K3 DragConfig: aktiv nur mit Funktion an, angemeldetem Benutzer, sichtbaren Untertickets und ohne alte Oberflaeche' do
    parent, child = make_issues
    user = User.find(2)
    mc_settings('subticket_move_enabled' => '1')
    RedmineMoveComments::DragUi.stub(:legacy_ui?, false) do
      assert RedmineMoveComments::DragConfig.active?(parent, user)
      assert_not RedmineMoveComments::DragConfig.active?(child, user), 'ohne Unterticket'
      assert_not RedmineMoveComments::DragConfig.active?(parent, User.anonymous), 'nicht angemeldet'
      assert_not RedmineMoveComments::DragConfig.active?(Issue.new, user), 'nicht gespeichert'
      assert_not RedmineMoveComments::DragConfig.active?(nil, user)
      mc_settings('subticket_move_enabled' => '0')
      assert_not RedmineMoveComments::DragConfig.active?(parent, user), 'Funktion aus'
    end
    mc_settings('subticket_move_enabled' => '1')
    RedmineMoveComments::DragUi.stub(:legacy_ui?, true) do
      assert_not RedmineMoveComments::DragConfig.active?(parent, user), 'alte Oberflaeche vorhanden'
    end
  end

  test 'K3 DragConfig: Ziele sind nur sichtbare Nachkommen mit Anzeigetext, build liefert nil ohne Oberflaeche' do
    parent, child = make_issues
    private_child = Issue.generate!(project_id: 1, subject: "#{P} privat", parent_issue_id: parent.id, is_private: true)
    parent.reload
    mc_settings('subticket_move_enabled' => '1')
    User.current = User.find(3) # dlopper: sieht das private Unterticket nicht
    RedmineMoveComments::DragUi.stub(:legacy_ui?, false) do
      config = RedmineMoveComments::DragConfig.build(parent, User.current, '/x/move')
      assert_equal [child.id], config[:targets].map { |t| t[:id] }
      assert_not_includes config[:targets].map { |t| t[:id] }, private_child.id
      assert_equal '/x/move', config[:moveUrl]
      assert_nil RedmineMoveComments::DragConfig.build(child, User.current, '/x/move')
    end
  end
end
