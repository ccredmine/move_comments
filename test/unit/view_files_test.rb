# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Q19: Die Partials liegen nur unter app/views/journals/. Die frueheren Kopien direkt unter app/views/
# wurden nie gerendert (render partial: 'notes_edit' sucht unter journals/ und application/) und sind entfernt.
class ViewFilesTest < MoveCommentsUnitTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)

  test 'Q19 Die toten Wurzel-Partials sind entfernt' do
    assert_not File.exist?(File.join(PLUGIN_ROOT, 'app/views/_notes_edit.erb'))
    assert_not File.exist?(File.join(PLUGIN_ROOT, 'app/views/_notes_error.js.erb'))
  end

  test 'Q19 Rails loest notes_edit und notes_error im Journals-Controller zu den Dateien unter journals/ auf' do
    lookup = JournalsController.new.lookup_context
    prefixes = JournalsController._prefixes
    edit = lookup.find_all('notes_edit', prefixes, true).first
    error = lookup.find_all('notes_error', prefixes, true, [], formats: [:js]).first
    assert edit, 'Partial notes_edit nicht gefunden'
    assert error, 'Partial notes_error nicht gefunden'
    assert_equal File.join(PLUGIN_ROOT, 'app/views/journals/_notes_edit.erb'), File.realpath(edit.identifier)
    assert_equal File.join(PLUGIN_ROOT, 'app/views/journals/_notes_error.js.erb'), File.realpath(error.identifier)
  end

  test 'Q19 Es bleibt je Partial genau eine Datei im Plugin' do
    files = Dir[File.join(PLUGIN_ROOT, 'app/views/**/_notes_{edit,error}*')].map { |f| f.sub("#{PLUGIN_ROOT}/", '') }.sort
    assert_equal %w[app/views/journals/_notes_edit.erb app/views/journals/_notes_error.js.erb], files
  end
end
