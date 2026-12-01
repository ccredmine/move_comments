require File.expand_path('../test_helper', __dir__)

# Bestandstests des Formular-Hooks im Bearbeiten-Formular eines Kommentars
# (F05, F06 Edit-Teil, F07, F17, F18, F19). Das Browserverhalten (JavaScript) prueft test/browser.
class JournalFormHookTest < MoveCommentsFunctionalTestCase
  tests JournalsController

  P = MoveCommentsTestSupport::PREFIX

  def setup
    super
    mc_grant_note_permissions
    mc_settings
    @request.session[:user_id] = 2
  end

  # Liefert das Formular-HTML aus der JS-Antwort von GET /journals/:id/edit als Nokogiri-Fragment
  def edit_form(journal)
    get :edit, params: { id: journal.id }, xhr: true
    assert_response :success
    @journal_id = journal.id
    @html = mc_unescape_js(response.body)
    Nokogiri::HTML::DocumentFragment.parse(@html)
  end

  # Q08: Alle IDs des Partials tragen die Journal-ID als Suffix
  def field_id
    "new_issue_id_#{@journal_id}"
  end

  def static_list(doc)
    doc.at_css("#ticket-list-#{@journal_id}")
  end

  def rows(doc)
    doc.css('.ticket-item')
  end

  def ids_in(doc)
    rows(doc).map { |r| r.at_css('div').text.delete('#').to_i }
  end

  # ---- F05 ------------------------------------------------------------------------------

  test 'F05 F04 Vorgabe: ID-Feld mit Ueberschrift und Platzhalter, vor dem Speichern-Button, sonst nichts' do
    journal = mc_journal(Issue.find(1), "#{P} Formular")
    doc = edit_form(journal)

    field = doc.at_css("input##{field_id}")
    assert field, 'Feld new_issue_id fehlt'
    assert_equal 'new_issue_id', field['name']
    assert_equal 'text', field['type']
    assert_equal 'ID...', field['placeholder']
    assert_includes field['style'], 'width: 80px'
    assert_includes doc.text, 'Move comment to another issue'

    assert_operator @html.index(%(id="#{field_id}")), :<, @html.index('type="submit"')
    # Vorgabe: keine Suche, keine Liste, kein Autocomplete-Skript
    assert_nil doc.at_css('[id^="ticket_search"]')
    assert_nil doc.at_css('[id^="ticket-autocomplete-list"]')
    assert_nil static_list(doc)
    assert_not_includes @html, 'autocompleteTickets'
  end

  test 'F05 Das Formular kennt Quellprojekt-ID und -Namen fuer die Projektpruefung' do
    journal = mc_journal(Issue.find(1), "#{P} Projekt")
    edit_form(journal)
    assert_includes @html, 'var MC_ORIGIN_PROJECT_ID = 1;'
    assert_includes @html, 'var MC_ORIGIN_PROJECT_NAME = "eCookbook";'
    assert_includes @html, 'data-mc-check-url="/move_comments_search/check_issue_project"'
    assert_includes @html, "MC_CHECK_URL + '?issue_id='"
    assert_includes @html, 'mc-warn-overlay'
  end

  test 'Q09 Die Adressen der Such-Endpunkte stehen als data-Attribute am Block und kommen von den Routen-Helfern' do
    mc_settings('enable_ticket_search' => '1')
    doc = edit_form(mc_journal(Issue.find(1), "#{P} Adressen"))
    block = doc.at_css("#mc-move-#{@journal_id}")
    assert block
    assert_equal '/move_comments_search/check_issue_project', block['data-mc-check-url']
    assert_equal '/move_comments_search/issues', block['data-mc-search-url']
    assert_not_includes @html, "fetch('/move_comments_search"
  end

  test 'Q09 Mit relative_url_root (Redmine unter /redmine) tragen die Adressen das Praefix' do
    mc_settings('enable_ticket_search' => '1')
    journal = mc_journal(Issue.find(1), "#{P} Unterpfad")
    @request.env['SCRIPT_NAME'] = '/redmine'
    block = edit_form(journal).at_css("#mc-move-#{journal.id}")
    assert_equal '/redmine/move_comments_search/check_issue_project', block['data-mc-check-url']
    assert_equal '/redmine/move_comments_search/issues', block['data-mc-search-url']
  end

  test 'F05 Die deutsche Oberflaeche zeigt die deutsche Ueberschrift' do
    User.find(2).update_column(:language, 'de')
    journal = mc_journal(Issue.find(1), "#{P} deutsch")
    assert_includes edit_form(journal).text, 'Kommentar zu anderem Ticket verschieben'
  end

  # ---- F06 (Edit-Teil) -----------------------------------------------------------------------

  test 'F06 Ohne Recht keine Bearbeitung: fremder Kommentar bei nur edit_own_issue_notes ergibt 403, kein Feld' do
    journal = mc_journal(Issue.find(1), "#{P} fremd", user: User.find(2))
    @request.session[:user_id] = 3
    get :edit, params: { id: journal.id }, xhr: true
    assert_response :forbidden
    assert_not_includes response.body, 'new_issue_id'
  end

  test 'F06 Eigener Kommentar mit edit_own_issue_notes darf bearbeitet werden' do
    journal = mc_journal(Issue.find(1), "#{P} eigener", user: User.find(3))
    @request.session[:user_id] = 3
    get :edit, params: { id: journal.id }, xhr: true
    assert_response :success
    assert_includes response.body, 'new_issue_id'
  end

  test 'F06 Ohne Anmeldung ergibt die Bearbeitung 401 (XHR)' do
    journal = mc_journal(Issue.find(1), "#{P} anonym")
    @request.session[:user_id] = nil
    get :edit, params: { id: journal.id }, xhr: true
    assert_response :unauthorized
  end

  # ---- F07 ------------------------------------------------------------------------------

  test 'F07 Mit enable_ticket_search=1 erscheinen Suchfeld, Ergebnis-Container und Autocomplete-Skript' do
    mc_settings('enable_ticket_search' => '1')
    doc = edit_form(mc_journal(Issue.find(1), "#{P} Suche"))

    search = doc.at_css("input#ticket_search_#{@journal_id}")
    assert search
    assert_equal 'Search tickets...', search['placeholder']
    assert_equal 'off', search['autocomplete']
    assert_nil search['oninput'] # Q08: kein globales autocompleteTickets mehr, Listener am eigenen Feld
    assert_includes search['style'], 'width: 260px'

    list = doc.at_css("#ticket-autocomplete-list-#{@journal_id}")
    assert list
    assert_includes list['style'], 'display: none'
    assert_includes list['style'], 'pointer-events: none'
    assert_includes list['style'], 'z-index: 9999'
    assert_not_includes @html, 'window.autocompleteTickets'
    assert_includes @html, 'data-mc-search-url="/move_comments_search/issues"'
    assert_includes @html, "MC_SEARCH_URL + '?term='"
  end

  test 'F07 Mit enable_ticket_search=0 fehlen Feld, Container und Skript' do
    doc = edit_form(mc_journal(Issue.find(1), "#{P} ohne Suche"))
    assert_nil doc.at_css('[id^="ticket_search"]')
    assert_nil doc.at_css('[id^="ticket-autocomplete"]')
    assert_not_includes @html, 'window.autocompleteTickets'
  end

  # ---- F17 ------------------------------------------------------------------------------

  test 'F17 Mit show_user_tickets=1 erscheint die Ticketliste mit ID, Betreff und Hinweis' do
    mc_settings('show_user_tickets' => '1')
    long = Issue.generate!(project_id: 1, subject: "#{P} " + 'x' * 80)
    mc_journal(long, "#{P} Kommentar lang")
    doc = edit_form(mc_journal(Issue.find(1), "#{P} Liste"))

    assert static_list(doc)
    assert_includes doc.text, 'Click to select'
    row = rows(doc).find { |r| r.at_css('div').text == "##{long.id}" }
    assert row
    assert_equal 45, row.css('div')[1].text.length # truncate auf 45 Zeichen
    assert row.css('div')[1].text.end_with?('...')
    assert_includes row['onclick'], "document.getElementById('#{field_id}').value='#{long.id}'"
  end

  test 'F17 Mit show_user_tickets=0 (Vorgabe) oder leerer Auswahl keine Liste und kein Hinweis' do
    doc = edit_form(mc_journal(Issue.find(1), "#{P} keine Liste"))
    assert_nil static_list(doc)
    assert_not_includes doc.text, 'Click to select'

    mc_settings('show_user_tickets' => '1', 'show_commented_tickets' => '0', 'show_owned_tickets' => '0')
    doc = edit_form(mc_journal(Issue.find(1), "#{P} leere Auswahl"))
    assert_nil static_list(doc)
    assert_not_includes doc.text, 'Click to select'
  end

  # ---- F18 ------------------------------------------------------------------------------

  test 'F18 Basis ist der Autor des Kommentars, nur Quellprojekt, sortiert nach ID, ohne Dubletten' do
    mc_settings('show_user_tickets' => '1')
    ids = [3, 2, 7].map(&:itself)
    ids.each { |i| mc_journal(Issue.find(i), "#{P} von dlopper #{i}", user: User.find(3)) }
    mc_journal(Issue.find(2), "#{P} noch einer von dlopper", user: User.find(3))
    mc_journal(Issue.find(4), "#{P} anderes Projekt", user: User.find(3)) # Projekt 2: nicht in der Liste
    mc_journal(Issue.find(8), "#{P} nur jsmith", user: User.find(2))

    journal = mc_journal(Issue.find(1), "#{P} Quelle", user: User.find(3)) # angemeldet ist jsmith
    doc = edit_form(journal)

    assert_equal [2, 3, 7], ids_in(doc) # das Ursprungsticket 1 steht nicht in der Liste (Q26)
  end

  test 'F18 Private Notizen zaehlen mit; das Ursprungsticket wird ausgeschlossen (Q26)' do
    mc_settings('show_user_tickets' => '1')
    mc_journal(Issue.find(7), "#{P} privat", user: User.find(3), private_notes: true)
    journal = mc_journal(Issue.find(1), "#{P} Quelle", user: User.find(3))
    assert_equal [7], ids_in(edit_form(journal))
  end

  test 'F18 show_owned_tickets=1 nimmt dem Autor zugewiesene Tickets auf, auch ohne Kommentar' do
    mc_settings('show_user_tickets' => '1', 'show_owned_tickets' => '1', 'show_commented_tickets' => '0')
    journal = mc_journal(Issue.find(1), "#{P} Quelle", user: User.find(3))
    # Ticket 2 und 3 sind dlopper zugewiesen (Fixtures), Ticket 1 nicht (kommentiert, aber Quelle aus)
    assert_equal [2, 3], ids_in(edit_form(journal))
  end

  test 'Q05 F18 Nur fuer den angemeldeten Bearbeiter sichtbare Tickets erscheinen: ein privates Ticket fehlt in der Liste' do
    mc_settings('show_user_tickets' => '1')
    hidden = Issue.generate!(project_id: 1, subject: "#{P} geheim", is_private: true, author_id: 2, assigned_to_id: 2)
    visible_issue = Issue.generate!(project_id: 1, subject: "#{P} offen")
    mc_journal(hidden, "#{P} Kommentar im privaten Ticket", user: User.find(3))
    mc_journal(visible_issue, "#{P} Kommentar im offenen Ticket", user: User.find(3))
    editor = User.find(3)
    assert_not hidden.reload.visible?(editor)

    journal = mc_journal(Issue.find(1), "#{P} eigener", user: editor)
    @request.session[:user_id] = editor.id
    doc = edit_form(journal)

    assert_includes ids_in(doc), visible_issue.id
    assert_not_includes ids_in(doc), hidden.id
    assert_not_includes doc.text, "#{P} geheim"
  end

  test 'F18 Hoechstens 15 Eintraege' do
    mc_settings('show_user_tickets' => '1')
    17.times { |i| mc_journal(Issue.generate!(project_id: 1, subject: "#{P} Menge #{i}"), "#{P} k #{i}", user: User.find(3)) }
    journal = mc_journal(Issue.find(1), "#{P} Quelle", user: User.find(3))
    assert_equal 15, rows(edit_form(journal)).size
  end

  # ---- F19 ------------------------------------------------------------------------------

  test 'F19 Mit show_project_info=1 steht der Projektname in der Ticketliste, sonst nicht' do
    mc_settings('show_user_tickets' => '1', 'show_project_info' => '1')
    doc = edit_form(mc_journal(Issue.find(1), "#{P} mit Projekt"))
    info = doc.css('.ticket-item div').select { |d| d['style'].to_s.include?('font-size: 10px') }
    assert_not_empty info
    assert(info.all? { |d| d.text == 'eCookbook' })
    assert_includes info.first['style'], '#666'

    mc_settings('show_user_tickets' => '1', 'show_project_info' => '0')
    doc = edit_form(mc_journal(Issue.find(1), "#{P} ohne Projekt"))
    assert static_list(doc)
    assert_empty(doc.css('.ticket-item div').select { |d| d['style'].to_s.include?('font-size: 10px') })
  end

  # ---- Q08 ------------------------------------------------------------------------------

  test 'Q08 Alle IDs des Formularblocks sind je Journal eindeutig (Journal-ID als Suffix), der Parametername bleibt' do
    mc_settings('enable_ticket_search' => '1', 'show_user_tickets' => '1')
    mc_journal(Issue.find(2), "#{P} Basis der Ticketliste")
    first = mc_journal(Issue.find(1), "#{P} Eins")
    doc1 = edit_form(first)
    second = mc_journal(Issue.find(1), "#{P} Zwei")
    doc2 = edit_form(second)

    # nur die IDs dieses Plugins (die Kern-Checkbox journal_private_notes ist nicht Sache des Plugins)
    plugin_ids = ->(doc) { doc.css('[id]').map { |e| e['id'] }.grep(/new_issue_id|ticket/) }
    ids1 = plugin_ids.call(doc1)
    ids2 = plugin_ids.call(doc2)
    assert_empty ids1 & ids2, 'zwei Formulare auf einer Seite duerfen keine ID teilen'
    assert_equal ids1.size, ids1.uniq.size
    [first, second].zip([ids1, ids2]).each do |journal, ids|
      %W[new_issue_id_#{journal.id} ticket_search_#{journal.id} ticket-autocomplete-#{journal.id}
         ticket-autocomplete-list-#{journal.id} ticket-list-#{journal.id}].each do |id|
        assert_includes ids, id
      end
    end
    assert_equal 'new_issue_id', doc2.at_css("input#new_issue_id_#{second.id}")['name']
  end
end
