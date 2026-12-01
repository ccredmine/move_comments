require File.expand_path('../test_helper', __dir__)

# Bestandstests des Verschiebens ueber die Kern-Aktion PUT /journals/:id
# (F25, F29, F33, F34, F37, F38, F39, F41, F43 sowie F06 fuer die Aktualisierung).
class JournalsMoveTest < MoveCommentsFunctionalTestCase
  tests JournalsController

  P = MoveCommentsTestSupport::PREFIX

  def setup
    super
    mc_grant_note_permissions
    mc_settings
    @request.session[:user_id] = 2
    @source = Issue.find(1)
    @target = Issue.find(2)
  end

  def update(journal, notes, new_issue_id: nil, format: nil, xhr: true, extra: {})
    params = { id: journal.id, journal: { notes: notes } }.merge(extra)
    params[:new_issue_id] = new_issue_id unless new_issue_id.nil?
    if format
      put :update, params: params, format: format
    else
      put :update, params: params, xhr: xhr
    end
  end

  # ---- F25 ------------------------------------------------------------------------------

  test 'F25 Verschieben per AJAX: Kern speichert zuerst die Bearbeitung, das neue Journal traegt den neuen Text' do
    journal = mc_journal(@source, "#{P} alter Text")
    new_text = "#{P} neuer Text"

    update(journal, new_text, new_issue_id: @target.id)

    assert_response :success
    assert_nil Journal.find_by(id: journal.id)
    moved = mc_moved_journals(@target, new_text)
    assert_equal 1, moved.size
    assert_equal 2, moved.first.user_id
    # Der Kern entfernt die Zeile aus der Quellticket-Seite, es gibt keine Erfolgsmeldung
    assert_includes response.body, %($("#change-#{journal.id}").remove();)
    assert_empty flash.to_h
    assert_not_includes response.body, 'alert('
  end

  test 'Q04 Verschieben ueber die Kern-Aktion: updated_by und updated_on des Zieltickets sind gesetzt' do
    @target.update_columns(updated_on: 10.days.ago)
    journal = mc_journal(@source, "#{P} Spur")

    update(journal, "#{P} Spur neu", new_issue_id: @target.id)

    moved = mc_moved_journals(@target, "#{P} Spur neu").first
    assert_equal 2, moved.updated_by_id
    assert_in_delta Time.current.to_f, @target.reload.updated_on.to_f, 60
  end

  test 'F25 Die Bearbeitung des Kerns wirkt vor dem Verschieben auch auf private_notes' do
    Role.find(1).add_permission!(:set_notes_private)
    journal = mc_journal(@source, "#{P} wird privat")
    put :update, params: { id: journal.id, journal: { notes: "#{P} jetzt privat", private_notes: '1' },
                           new_issue_id: @target.id }, xhr: true
    assert_response :success
    moved = mc_moved_journals(@target, "#{P} jetzt privat")
    assert_equal 1, moved.size
    assert moved.first.private_notes
  end

  # ---- F29 ------------------------------------------------------------------------------

  test 'F29 Bleiben Details am Quell-Journal, wird es ohne Notiz neu gerendert statt entfernt' do
    journal = mc_journal(@source, "#{P} mit Detail")
    JournalDetail.create!(journal: journal, property: 'attr', prop_key: 'status_id', old_value: '1', value: '2')

    update(journal, "#{P} mit Detail neu", new_issue_id: @target.id)

    assert_response :success
    assert_nil Journal.find(journal.id).notes
    assert_includes response.body, %($("#change-#{journal.id}").attr('class', 'journal has-details');)
    assert_not_includes response.body, %($("#change-#{journal.id}").remove();)
    assert_equal 1, mc_moved_journals(@target, "#{P} mit Detail neu").size
  end

  # ---- F33 / F34 / Q01 -------------------------------------------------------------------

  test 'F33 Q01 Das Zielticket wird geprueft: Verschieben in ein unsichtbares Projekt wird abgelehnt (Alert, nichts verschoben)' do
    dlopper = User.find(3)
    private_issue = Issue.find(4) # Projekt 2, privat, dlopper ist dort kein Mitglied
    assert_not private_issue.visible?(dlopper)
    assert_not dlopper.allowed_to?(:add_issue_notes, private_issue.project)

    journal = mc_journal(@source, "#{P} in fremdes Projekt", user: dlopper)
    @request.session[:user_id] = dlopper.id

    assert_no_difference 'Journal.count' do
      update(journal, "#{P} in fremdes Projekt neu", new_issue_id: private_issue.id)
    end

    assert_response :success
    # Die Bearbeitung des Kerns bleibt gespeichert, der Kommentar bleibt im Quellticket
    assert_equal "#{P} in fremdes Projekt neu", Journal.find(journal.id).notes
    assert_equal @source.id, Journal.find(journal.id).journalized_id
    assert_empty mc_moved_journals(private_issue, "#{P} in fremdes Projekt neu")
    # dieselbe Meldung wie bei einer unbekannten ID (kein Hinweis, ob das Ticket existiert)
    assert_includes response.body, "alert('Wrong target issue ID specified: #{private_issue.id}."
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'F33 Q01 Sichtbares Ziel ohne add_issue_notes: abgelehnt wie ein unbekanntes Ziel' do
    Role.find(2).remove_permission!(:add_issue_notes)
    dlopper = User.find(3)
    assert @target.visible?(dlopper)
    journal = mc_journal(@source, "#{P} ohne Notizrecht", user: dlopper)
    @request.session[:user_id] = dlopper.id

    assert_no_difference 'Journal.count' do
      update(journal, "#{P} ohne Notizrecht", new_issue_id: @target.id)
    end
    assert_includes response.body, "alert('Wrong target issue ID specified: #{@target.id}."
  end

  test 'F33 Das Quellticket wird vom Kern geprueft: ohne Recht 403, nichts wird verschoben' do
    journal = mc_journal(@source, "#{P} fremder Kommentar", user: User.find(2))
    @request.session[:user_id] = 3 # Developer hat nur edit_own_issue_notes

    assert_no_difference 'Journal.count' do
      update(journal, "#{P} Angriff", new_issue_id: @target.id)
    end
    assert_response :forbidden
    assert_equal "#{P} fremder Kommentar", Journal.find(journal.id).notes
    assert_equal @source.id, Journal.find(journal.id).journalized_id
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'F06 F33 Ohne Anmeldung ergibt die Aktualisierung 401 und verschiebt nichts' do
    journal = mc_journal(@source, "#{P} anonym")
    @request.session[:user_id] = nil
    assert_no_difference 'Journal.count' do
      update(journal, "#{P} anonym neu", new_issue_id: @target.id)
    end
    assert_response :unauthorized
  end

  test 'Q02 F34 Ziel gleich Quellticket: Alert wie bei unbekannter ID, Journal bleibt unveraendert (gleiche ID)' do
    journal = mc_journal(@source, "#{P} Selbstverschiebung")
    assert_no_difference 'Journal.count' do
      update(journal, "#{P} Selbstverschiebung neu", new_issue_id: @source.id)
    end
    assert_response :success
    assert_includes response.body, "alert('Wrong target issue ID specified: #{@source.id}."
    moved = mc_moved_journals(@source, "#{P} Selbstverschiebung neu")
    assert_equal [journal.id], moved.map(&:id)
    assert_empty MoveCommentsTestRecorder.calls
  end

  # ---- F37 ------------------------------------------------------------------------------

  test 'F37 redirect_after_move=1: die JS-Antwort leitet auf das Zielticket um' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source, "#{P} Redirect")
    update(journal, "#{P} Redirect", new_issue_id: @target.id)
    assert_response :success
    assert_includes response.body, %(window.location = "/issues/#{@target.id}";)
  end

  test 'Q09 F37 Mit relative_url_root (Redmine unter /redmine) fuehrt die Weiterleitung auf /redmine/issues/<id>' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source, "#{P} Redirect mit Unterpfad")
    mc_with_relative_url_root('/redmine') do
      update(journal, "#{P} Redirect mit Unterpfad", new_issue_id: @target.id)
    end
    assert_response :success
    assert_includes response.body, %(window.location = "/redmine/issues/#{@target.id}";)
  end

  test 'F37 redirect_after_move=0 (Vorgabe): keine Weiterleitung' do
    journal = mc_journal(@source, "#{P} kein Redirect")
    update(journal, "#{P} kein Redirect", new_issue_id: @target.id)
    assert_not_includes response.body, 'window.location'
  end

  test 'F37 Ohne Verschieben (ohne ID oder ungueltige ID) keine Weiterleitung' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source, "#{P} nichts verschoben")
    update(journal, "#{P} nichts verschoben neu")
    assert_not_includes response.body, 'window.location'
    update(journal, "#{P} nichts verschoben neu", new_issue_id: '99999999')
    assert_not_includes response.body, 'window.location'
  end

  # ---- F38 ------------------------------------------------------------------------------

  test 'F38 Ungueltige Ziel-ID: Bearbeitung bleibt gespeichert, nichts verschoben, JS-Alert mit der ID' do
    journal = mc_journal(@source, "#{P} falsche ID")
    assert_no_difference 'Journal.count' do
      update(journal, "#{P} falsche ID bearbeitet", new_issue_id: '99999999')
    end
    assert_response :success
    assert_equal "#{P} falsche ID bearbeitet", Journal.find(journal.id).notes
    assert_includes response.body,
                    "alert('Wrong target issue ID specified: 99999999. The comment will not be moved!');"
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'F38 Die ID wird HTML-escaped in das Alert eingesetzt (Anfuehrungszeichen als Entities)' do
    journal = mc_journal(@source, "#{P} Escape")
    update(journal, "#{P} Escape", new_issue_id: %(a'b"c))
    assert_includes response.body, 'a&#39;b&quot;c'
  end

  test 'Q14 F38 Reine Buchstaben und Mischformen wie 2abc sind ungueltig' do
    journal = mc_journal(@source, "#{P} Formate")
    ['abc', '2abc'].each do |bad|
      assert_no_difference 'Journal.count' do
        update(journal, "#{P} Formate", new_issue_id: bad)
      end
      assert_includes response.body, "alert('Wrong target issue ID specified: #{CGI.escapeHTML(bad)}."
    end
  end

  test 'Q14 Eine ID mit fuehrendem # wird akzeptiert (wie die Suche sie liefert)' do
    journal = mc_journal(@source, "#{P} Raute")
    update(journal, "#{P} Raute", new_issue_id: "##{@target.id}")
    assert_response :success
    assert_not_includes response.body, 'alert('
    assert_equal 1, mc_moved_journals(@target, "#{P} Raute").size
    assert_nil Journal.find_by(id: journal.id)
  end

  # ---- F39 ------------------------------------------------------------------------------

  test 'Q07 F39 Leerer Text mit Ziel-ID: nichts wird verschoben, der Alert meldet es, kein Folge-Hook, Journal bleibt mit leerer Notiz' do
    journal = mc_journal(@source, "#{P} wird geleert")
    assert_no_difference 'Journal.count' do
      update(journal, '', new_issue_id: @target.id)
    end
    assert_response :success
    assert_equal '', Journal.find(journal.id).notes.to_s
    assert_includes response.body, "alert('Wrong target issue ID specified: #{@target.id}."
    assert_includes response.body, %($("#change-#{journal.id}").remove();)
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'Q07 Leerer Text mit Ziel-ID und redirect_after_move=1: keine Weiterleitung auf das Zielticket' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source, "#{P} wird geleert, Weiterleitung")
    update(journal, '', new_issue_id: @target.id)
    assert_not_includes response.body, 'window.location'
  end

  test 'Q03 F40 Fehler mitten im Verschieben: die Anfrage bricht ab, es bleibt kein Teilzustand (Rollback)' do
    journal = mc_journal(@source, "#{P} Abbruch")
    attachment, = mc_journal_attachment(journal, 'mc-abbruch.txt')
    journals_before = Journal.count

    JournalDetail.stub(:create!, ->(*_args, **_kw) { raise 'simulierter Fehler beim Anlegen des Details' }) do
      # Im Test erscheint der Fehler als Ausnahme, im Betrieb als Antwort 500
      assert_raises(RuntimeError) { update(journal, "#{P} Abbruch neu", new_issue_id: @target.id) }
    end

    # Die Bearbeitung des Kerns (eigener, frueherer Schritt) bleibt gespeichert; das Verschieben nicht
    assert_equal "#{P} Abbruch neu", Journal.find(journal.id).notes
    assert_equal @source.id, Journal.find(journal.id).journalized_id
    assert_equal journals_before, Journal.count
    assert_empty mc_moved_journals(@target, "#{P} Abbruch neu")
    assert_equal @source.id, attachment.reload.container_id
    assert_equal 1, JournalDetail.where(journal_id: journal.id, property: 'attachment').count
    assert_empty MoveCommentsTestRecorder.calls
  end

  # ---- F41 ------------------------------------------------------------------------------

  test 'F41 HTML-Aufruf: 302 auf das Quellticket, das Verschieben gelingt' do
    journal = mc_journal(@source, "#{P} HTML")
    update(journal, "#{P} HTML neu", new_issue_id: @target.id, xhr: false)
    assert_redirected_to "/issues/#{@source.id}"
    assert_equal 1, mc_moved_journals(@target, "#{P} HTML neu").size
  end

  test 'F41 HTML-Aufruf mit ungueltiger ID bleibt stumm: 302, nichts verschoben, keine Meldung' do
    journal = mc_journal(@source, "#{P} HTML falsch")
    assert_no_difference 'Journal.count' do
      update(journal, "#{P} HTML falsch", new_issue_id: '99999999', xhr: false)
    end
    assert_redirected_to "/issues/#{@source.id}"
    assert_empty flash.to_h
  end

  test 'F41 HTML-Aufruf mit redirect_after_move=1 leitet weiter auf das Quellticket, nicht auf das Ziel' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source, "#{P} HTML Redirect")
    update(journal, "#{P} HTML Redirect", new_issue_id: @target.id, xhr: false)
    assert_redirected_to "/issues/#{@source.id}"
  end

  test 'F41 JSON-API mit API-Schluessel: 204 No Content, Verschieben gelingt, ungueltige ID bleibt stumm' do
    @request.session[:user_id] = nil
    key = User.find(2).api_key
    with_settings rest_api_enabled: '1' do
      journal = mc_journal(@source, "#{P} API")
      update(journal, "#{P} API neu", new_issue_id: @target.id, format: 'json', extra: { key: key })
      assert_response :no_content
      assert response.body.blank?
      assert_equal 1, mc_moved_journals(@target, "#{P} API neu").size

      other = mc_journal(@source, "#{P} API falsch")
      assert_no_difference 'Journal.count' do
        update(other, "#{P} API falsch", new_issue_id: '99999999', format: 'json', extra: { key: key })
      end
      assert_response :no_content
    end
  end

  # ---- F43 ------------------------------------------------------------------------------

  test 'F43 Speichern ohne Ziel-ID: Kernverhalten unveraendert, keine Meldung, keine Weiterleitung' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source, "#{P} nur speichern")
    assert_no_difference 'Journal.count' do
      update(journal, "#{P} nur gespeichert")
    end
    assert_response :success
    reloaded = Journal.find(journal.id)
    assert_equal "#{P} nur gespeichert", reloaded.notes
    assert_equal 2, reloaded.updated_by_id
    assert_equal @source.id, reloaded.journalized_id
    assert_not_includes response.body, 'alert('
    assert_not_includes response.body, 'window.location'
  end

  test 'F43 Leerer String als Ziel-ID gilt als nicht gesetzt' do
    journal = mc_journal(@source, "#{P} leere ID")
    assert_no_difference 'Journal.count' do
      update(journal, "#{P} leere ID neu", new_issue_id: '')
    end
    assert_not_includes response.body, 'alert('
  end
end
