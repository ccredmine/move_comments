# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Tests des Namensraums RedmineMoveComments (Code-Standard Abschnitt 11): Version, Settings-Wrapper,
# Log-Wrapper, Journal-Patch, Anmeldung der Listener und Verhalten ohne die weichen Nachbarn.
class RedmineMoveCommentsTest < MoveCommentsUnitTestCase
  def setup
    super
    mc_settings
  end

  # ---- VERSION ------------------------------------------------------------------------------

  test 'VERSION ist eine Semver-Nummer und die Plugin-Version kommt aus ihr' do
    assert_match(/\A\d+\.\d+\.\d+\z/, RedmineMoveComments::VERSION)
    assert_equal RedmineMoveComments::VERSION, Redmine::Plugin.find(:redmine_move_comments).version
  end

  # ---- Settings -----------------------------------------------------------------------------

  test 'Settings: DEFAULTS sind eingefroren, nur Strings, und ein Aufruf von all liefert immer einen neuen Hash' do
    assert_predicate RedmineMoveComments::Settings::DEFAULTS, :frozen?
    assert(RedmineMoveComments::Settings::DEFAULTS.all? { |key, value| key.is_a?(String) && value.is_a?(String) })
    assert_not_same RedmineMoveComments::Settings.all, RedmineMoveComments::Settings.all
  end

  # N1: Altstand (c250e21) liest den gespeicherten Hash unveraendert; ein fehlender Schluessel ist "aus".
  test 'N1 Settings: gespeicherte Teilwerte werden nicht aus DEFAULTS ergaenzt, fehlend heisst aus' do
    Setting.plugin_redmine_move_comments = { 'show_user_tickets' => '1' }
    Setting.clear_cache
    assert_equal '1', RedmineMoveComments::Settings['show_user_tickets']
    assert_nil RedmineMoveComments::Settings[:show_commented_tickets]
    assert_not RedmineMoveComments::Settings.bool('show_commented_tickets'), 'Vorgabe 1 darf bei fehlendem Schluessel nicht greifen'
    assert_equal({ 'show_user_tickets' => '1' }, RedmineMoveComments::Settings.all)
  end

  test 'N1 Settings: ein ausgeschaltetes show_commented_tickets (Schluessel fehlt im Hash) bleibt aus' do
    # Redmine speichert nur angehakte Kontrollkaestchen; ohne Haken fehlt der Schluessel.
    Setting.plugin_redmine_move_comments = { 'show_owned_tickets' => '1' }
    Setting.clear_cache
    assert_not RedmineMoveComments::Settings.bool('show_commented_tickets')
    assert_not RedmineMoveComments::Settings.bool('show_user_tickets')
  end

  test 'Settings: bool kennt 1 und true als an, alles andere als aus' do
    { '1' => true, 'true' => true, '0' => false, '' => false, 'yes' => false }.each do |value, expected|
      mc_settings('redirect_after_move' => value)
      assert_equal expected, RedmineMoveComments::Settings.bool('redirect_after_move'), "Wert #{value.inspect}"
    end
    assert_not RedmineMoveComments::Settings.bool('gibt_es_nicht')
  end

  # ---- K3: subticket_move_enabled (eigener Schluessel, Rueckfall auf journal_navigator, nur lesend) ------

  def mc_with_legacy(value, &block)
    legacy = value.nil? ? {} : { 'subticket_move_enabled' => value }
    RedmineMoveComments::Settings.stub(:legacy_raw, legacy, &block)
  end

  test 'K3 subticket_move_enabled: der Schluessel hat keinen Vorgabewert (sonst gaebe es nie einen Rueckfall)' do
    assert_not RedmineMoveComments::Settings::DEFAULTS.key?('subticket_move_enabled')
  end

  test 'K3 subticket_move_enabled: Fall 1, eigener Wert 1 gilt, auch wenn journal_navigator 0 hat' do
    mc_settings('subticket_move_enabled' => '1')
    mc_with_legacy('0') { assert RedmineMoveComments::Settings.subticket_move_enabled? }
  end

  test 'K3 subticket_move_enabled: Fall 2, eigener Wert 0 gilt, auch wenn journal_navigator 1 hat' do
    mc_settings('subticket_move_enabled' => '0')
    mc_with_legacy('1') { assert_not RedmineMoveComments::Settings.subticket_move_enabled? }
  end

  test 'K3 subticket_move_enabled: Fall 3, nicht gesetzt faellt auf den Wert von journal_navigator zurueck' do
    mc_settings
    mc_with_legacy('1') { assert RedmineMoveComments::Settings.subticket_move_enabled? }
    mc_with_legacy('0') { assert_not RedmineMoveComments::Settings.subticket_move_enabled? }
    mc_settings('subticket_move_enabled' => '')
    mc_with_legacy('1') { assert RedmineMoveComments::Settings.subticket_move_enabled?, 'leer zaehlt als nicht gesetzt' }
  end

  test 'K3 subticket_move_enabled: Fall 4, nicht gesetzt und journal_navigator fehlt ergibt aus' do
    mc_settings
    mc_with_legacy(nil) { assert_not RedmineMoveComments::Settings.subticket_move_enabled? }
  end

  test 'K3 subticket_move_enabled: legacy_raw ist leer ohne journal_navigator, liest sonst nur und schreibt nie' do
    Redmine::Plugin.stub(:installed?, false) { assert_equal({}, RedmineMoveComments::Settings.legacy_raw) }
    # Der Zugriff Setting.plugin_redmine_journal_navigator gibt es nur mit installiertem Nachbarn.
    skip 'journal_navigator nicht installiert (nur der Teil ohne Nachbarn wurde geprueft)' unless
      Setting.respond_to?(:plugin_redmine_journal_navigator)

    Redmine::Plugin.stub(:installed?, true) do
      Setting.stub(:plugin_redmine_journal_navigator, { 'subticket_move_enabled' => '1' }) do
        assert_equal({ 'subticket_move_enabled' => '1' }, RedmineMoveComments::Settings.legacy_raw)
      end
    end
  end

  test 'K3 subticket_move_enabled: ein Lesefehler beim alten Ort ergibt aus' do
    mc_settings
    Redmine::Plugin.stub(:installed?, ->(*) { raise StandardError, 'simuliert' }) do
      assert_not RedmineMoveComments::Settings.subticket_move_enabled?
    end
  end

  test 'Settings: ein Fehler beim Lesen ergibt einen leeren Hash (alles aus)' do
    Setting.stub(:plugin_redmine_move_comments, -> { raise StandardError, 'simuliert' }) do
      assert_equal({}, RedmineMoveComments::Settings.all)
      assert_not RedmineMoveComments::Settings.bool('show_commented_tickets')
    end
  end

  # ---- Log ----------------------------------------------------------------------------------

  test 'Log: Praefix ist die Plugin-ID, Fehlermeldungen werden auf eine Zeile gekuerzt' do
    assert_equal '[redmine_move_comments]', RedmineMoveComments::LOG_PREFIX
    lines = []
    Rails.logger.stub(:warn, ->(line) { lines << line }) { RedmineMoveComments.log(:warn, 'Hallo') }
    assert_equal ['[redmine_move_comments] Hallo'], lines

    text = RedmineMoveComments.describe_error(RuntimeError.new("eins\nzwei#{'x' * 500}"))
    assert text.start_with?('RuntimeError: eins zwei')
    assert_not_includes text, "\n"
    assert_equal RedmineMoveComments::LOG_MESSAGE_LIMIT + 'RuntimeError: '.size, text.size
  end

  # ---- Journal-Patch und Listener -----------------------------------------------------------

  test 'Journal-Patch: Accessoren liegen am Journal, apply ist idempotent' do
    before = Journal.ancestors.count(RedmineMoveComments::Patches::JournalPatch)
    2.times { RedmineMoveComments::Patches.apply }
    assert_equal 1, before
    assert_equal 1, Journal.ancestors.count(RedmineMoveComments::Patches::JournalPatch)

    journal = Journal.new
    assert_nil journal.wrong_new_issue_id
    assert_nil journal.moved_to_issue_id
    journal.wrong_new_issue_id = '5'
    journal.moved_to_issue_id = 6
    assert_equal ['5', 6], [journal.wrong_new_issue_id, journal.moved_to_issue_id]
  end

  test 'Hooks.register meldet alle Listener-Klassen an' do
    assert_equal [::MoveCommentsHooks, ::MoveCommentsViewHooks, RedmineMoveComments::Hooks::PluginsLoadedHook],
                 RedmineMoveComments::Hooks.register
    assert(Redmine::Hook.hook_listeners(:view_layouts_base_html_head).any? { |l| l.instance_of?(::MoveCommentsViewHooks) })
  end

  test 'Die Hooks fangen Renderfehler ab und liefern eine leere Ausgabe' do
    controller = Object.new
    controller.define_singleton_method(:render_to_string) { |*| raise 'simuliert' }
    assert_equal '', mc_listener.view_journals_notes_form_after_notes(controller: controller, journal: Journal.new)
    journal = Journal.new
    journal.wrong_new_issue_id = '9'
    assert_nil mc_listener.view_journals_update_js_bottom(controller: controller, journal: journal)

    view_listener = Redmine::Hook.hook_listeners(:view_layouts_base_html_head).find { |l| l.instance_of?(::MoveCommentsViewHooks) }
    issues_controller = IssuesController.new
    view_listener.stub(:stylesheet_link_tag, ->(*) { raise 'simuliert' }) do
      assert_equal '', view_listener.view_layouts_base_html_head(controller: issues_controller)
    end
  end

  # ---- Anbieter fehlt (weiche Abhaengigkeiten, Abschnitt 11 Punkt 4) ----------------------------

  test 'Anbieter fehlt: ohne redmine_sendmail und redmine_mail_handler wird trotzdem verschoben' do
    hide_neighbour_constants(:RedmineSendmailDispatch, :MailHandlerJournalMail) do
      assert_not defined?(RedmineSendmailDispatch)
      assert_not defined?(MailHandlerJournalMail)
      mc_grant_note_permissions
      notes = "#{MoveCommentsTestSupport::PREFIX} ohne Nachbarn"
      journal = mc_journal(Issue.find(1), notes)
      new_journal = mc_listener.controller_journals_edit_post(journal: journal, params: { 'new_issue_id' => '2' })
      assert_equal 2, new_journal.journalized_id
      assert_equal notes, new_journal.notes
      assert_nil Journal.find_by(id: journal.id)
    end
  end

  private

  # Entfernt die Konstanten der Nachbar-Plugins fuer die Dauer des Blocks (falls sie geladen sind).
  def hide_neighbour_constants(*names)
    saved = names.select { |name| Object.const_defined?(name, false) }.to_h { |name| [name, Object.const_get(name)] }
    saved.each_key { |name| Object.send(:remove_const, name) }
    yield
  ensure
    saved.each { |name, value| Object.const_set(name, value) }
  end
end
