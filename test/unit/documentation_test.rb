# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Code-Standard Abschnitt 13 und 14: update-change.md hat einen gueltigen Kopf mit der Plugin-Version, init.rb liest
# die Version aus VERSION, und das README enthaelt die festen Abschnitte und alle Einstellungsschluessel.
# Reine Dateipruefung, kein Zugriff auf Datenbank oder Mail.
class MoveCommentsDocumentationTest < ActiveSupport::TestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)
  MAX_CHANGE_FILE_BYTES = 256 * 1024
  README_SECTIONS = [
    'Voraussetzungen', 'Installation', 'Rücknahme', 'Funktionen', 'Berechtigungen',
    'Einstellungen', 'Schnittstellen', 'Tests', 'Version und Änderungen'
  ].freeze

  def change_file
    File.join(PLUGIN_ROOT, 'update-change.md')
  end

  def readme
    File.read(File.join(PLUGIN_ROOT, 'README.md'), encoding: 'UTF-8')
  end

  # Zerlegt die Datei wie RedmineChangeNews::Scanner: Kopf zwischen zwei '---'-Zeilen ganz oben, dann der Text.
  def split_change_file
    text = File.read(change_file, encoding: 'UTF-8')
    match = text.match(/\A---\s*\n(.*?)\n---\s*\n(.*)\z/m)
    assert match, 'update-change.md braucht einen Kopf zwischen zwei ---Zeilen ganz oben'
    [YAML.safe_load(match[1]), match[2]]
  end

  test 'update-change.md existiert und ist hoechstens 256 KB gross' do
    assert File.file?(change_file)
    assert_operator File.size(change_file), :<=, MAX_CHANGE_FILE_BYTES
  end

  test 'update-change.md hat einen gueltigen Kopf mit Titel und Version gleich RedmineMoveComments::VERSION' do
    header, = split_change_file
    assert_kind_of Hash, header
    assert_equal RedmineMoveComments::VERSION, header['version'].to_s
    assert_predicate header['title'].to_s.strip, :present?
    assert_operator header['title'].to_s.length, :<=, 255
  end

  test 'update-change.md hat nicht leeren Text ohne Wiki-Makros' do
    _, body = split_change_file
    assert_predicate body.strip, :present?
    assert_no_match(/\{\{.*\}\}/, body)
  end

  test 'Version: eine Quelle, init.rb liest sie, Plugin und Datei stimmen ueberein' do
    assert_match(/\A\d+\.\d+\.\d+\z/, RedmineMoveComments::VERSION)
    assert_equal RedmineMoveComments::VERSION, Redmine::Plugin.find(:redmine_move_comments).version
    init = File.read(File.join(PLUGIN_ROOT, 'init.rb'), encoding: 'UTF-8')
    assert_match(/^\s*version RedmineMoveComments::VERSION$/, init)
    assert_no_match(/^\s*version ['"]/, init)
  end

  test 'README.md enthaelt die Pflichtabschnitte des Standards' do
    assert_match(/\A# \S/, readme)
    headings = readme.scan(/^## (.+)$/).flatten.map(&:strip)
    README_SECTIONS.each do |section|
      assert_includes headings, section, "README.md fehlt der Abschnitt '#{section}'"
    end
  end

  test 'README.md nennt Plugin-ID, alle Einstellungsschluessel und die Hooks des Vertrags' do
    text = readme
    assert_includes text, 'redmine_move_comments'
    ([RedmineMoveComments::Settings::SUBTICKET_MOVE_KEY] + RedmineMoveComments::Settings::DEFAULTS.keys).each do |key|
      assert_includes text, "`#{key}`", "README.md nennt den Einstellungsschluessel #{key} nicht"
    end
    %w[controller_journals_edit_post move_comments_before_source_cleanup move_comments_after_journal_move].each do |hook|
      assert_includes text, "`#{hook}`", "README.md nennt den Hook #{hook} nicht"
    end
  end

  test 'README.md nennt die Routen des Plugins' do
    text = readme
    %w[/move_comments_search/issues /move_comments_search/check_issue_project /journal_navigator/move_comment
       /mail_handler/distributor/move_comment].each do |path|
      assert_includes text, path, "README.md nennt die Route #{path} nicht"
    end
  end
end
