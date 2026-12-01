# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Basis-Anschluss (0.5.0): init.rb verlangt ccredmine_base als ERSTE Zeile im register-Block, und vor dem Block steht
# nichts, was Konstanten der Basis braucht (sonst bricht der Start ohne Basis mit NameError ab statt mit
# Redmine::PluginRequirementError). Reine Dateipruefung der init.rb plus Pruefung der Registrierung; kein Zugriff auf
# Mail oder Netz.
class MoveCommentsBaseRequirementTest < MoveCommentsUnitTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)
  REQUIRES_LINE = "requires_redmine_plugin :ccredmine_base, version_or_higher: '1.0.0'"
  REGISTER_LINE = /^Redmine::Plugin\.register :redmine_move_comments do\s*$/

  def init_lines
    File.read(File.join(PLUGIN_ROOT, 'init.rb'), encoding: 'UTF-8').lines.map(&:rstrip)
  end

  def register_index
    index = init_lines.index { |line| line.match?(REGISTER_LINE) }
    assert index, 'init.rb enthaelt den Block Redmine::Plugin.register :redmine_move_comments'
    index
  end

  def code_before_block
    init_lines.first(register_index).reject { |line| line.strip.empty? || line.strip.start_with?('#') }
  end

  test 'Die Zeile requires_redmine_plugin :ccredmine_base ist die erste Zeile im register-Block' do
    first = init_lines.drop(register_index + 1).find { |line| !line.strip.empty? && !line.strip.start_with?('#') }
    assert_equal REQUIRES_LINE, first.to_s.strip
  end

  test 'Die Zeile requires_redmine_plugin :ccredmine_base steht genau einmal in init.rb' do
    assert_equal 1, init_lines.count { |line| line.include?('requires_redmine_plugin :ccredmine_base') }
  end

  test 'Vor dem register-Block steht nichts, was Konstanten der Basis braucht' do
    code = code_before_block
    assert_equal ["require 'redmine'", "require_relative 'lib/redmine_move_comments'",
                  'RedmineMoveComments::Patches.apply', 'RedmineMoveComments::Hooks.register'], code
    assert(code.none? { |line| line.include?('RedmineBase') })
  end

  test 'Die vor dem Block geladenen Dateien erben nicht von Klassen der Basis' do
    # Geladen wird vor dem Block: der Namensraum, die Patches und die Listener-Klassen (Hooks.register).
    files = [File.join(PLUGIN_ROOT, 'lib/redmine_move_comments.rb'), File.join(PLUGIN_ROOT, 'lib/redmine_move_comments/patches.rb'),
             File.join(PLUGIN_ROOT, 'lib/redmine_move_comments/hooks.rb'), File.join(PLUGIN_ROOT, 'lib/move_comments_hooks.rb'),
             File.join(PLUGIN_ROOT, 'lib/move_comments_view_hooks.rb'),
             File.join(PLUGIN_ROOT, 'lib/redmine_move_comments/hooks/plugins_loaded_hook.rb')] +
            Dir[File.join(PLUGIN_ROOT, 'lib/redmine_move_comments/patches/*.rb')]
    files.each do |file|
      assert_no_match(/<\s*RedmineBase::|include\s+RedmineBase::|extend\s+RedmineBase::/, File.read(file, encoding: 'UTF-8'),
                      "#{file} haengt beim Laden von der Basis ab")
    end
  end

  test 'Die Basis ist registriert, und zwar in der geforderten Version (1.0.0 oder hoeher)' do
    assert Redmine::Plugin.installed?(:ccredmine_base)
    assert_operator Gem::Version.new(Redmine::Plugin.find(:ccredmine_base).version.to_s), :>=, Gem::Version.new('1.0.0')
  end

  test 'Das Plugin ist registriert und sortiert hinter der Basis (Ladereihenfolge)' do
    assert_operator 'ccredmine_base', :<, 'redmine_move_comments'
    ids = Redmine::Plugin.registered_plugins.keys.map(&:to_s) # Reihenfolge der Registrierung = Ladereihenfolge
    assert_operator ids.index('ccredmine_base'), :<, ids.index('redmine_move_comments')
  end

  # Nachbesserung: Tokens, die die Basis unter body.theme-* ueberschreibt, aendern im Theme die Farbe; sie bleiben feste Werte.
  test 'Akzent-tief, Akzent-Text und Fokus der Ziehen-Oberflaeche sind feste Werte, keine Tokens der Basis' do
    css = File.read(File.join(PLUGIN_ROOT, 'assets/stylesheets/move_comments_drag.css'), encoding: 'UTF-8')
    { '--mc-drag-accent-deep' => '#3d6f99', '--mc-drag-accent-text' => '#2d5c9e', '--mc-drag-focus' => '#169' }.each do |name, value|
      assert_match(/^\s*#{Regexp.escape(name)}:\s*#{Regexp.escape(value)};/, css, "#{name} muss #{value} sein")
      assert_no_match(/^\s*#{Regexp.escape(name)}:\s*var\(--rds-/, css, "#{name} darf kein Token der Basis sein")
    end
  end

  test 'Kein Token der Basis, auf das die Plugin-Stylesheets verweisen, wird in einem Theme-Block der Basis ueberschrieben' do
    tokens_file = File.join(Redmine::Plugin.find(:ccredmine_base).directory, 'assets', 'stylesheets', 'tokens.css')
    skip 'tokens.css der Basis nicht gefunden' unless File.file?(tokens_file)
    tokens = File.read(tokens_file, encoding: 'UTF-8')
    theme_names = tokens.scan(/^body\.theme-[\w-]+\s*\{(.*?)\}/m).flatten.join("\n").scan(/(--rds-[\w-]+)\s*:/).flatten.uniq
    used = Dir[File.join(PLUGIN_ROOT, 'assets/stylesheets/*.css')].flat_map do |file|
      File.read(file, encoding: 'UTF-8').scan(/var\((--rds-[\w-]+)\)/).flatten
    end.uniq
    assert_empty used & theme_names, 'Diese Tokens aendern sich je nach Theme und duerfen nicht verwendet werden'
  end
end
