# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Bestandstests des Verschiebe-Hooks ohne Controller (F42: Aufruf aus fremdem Code):
# F25 bis F29, F32, F34, F36 bis F40, F43 und die Hook-Teile von F05, F37, F38.
# Alle Tests halten den Ist-Zustand von c250e21 fest, auch fehlerhaftes Verhalten.
class MoveCommentsHooksTest < MoveCommentsUnitTestCase
  ISSUE_SOURCE = 1
  ISSUE_TARGET = 2

  def setup
    super
    mc_settings
    @listener = mc_listener
    @source_issue = Issue.find(ISSUE_SOURCE)
    @target_issue = Issue.find(ISSUE_TARGET)
  end

  # Ruft den Controller-Hook so auf, wie der Kern es tut (Journal plus Parameter-Hash)
  def move!(journal, target_id)
    @listener.controller_journals_edit_post(journal: journal, params: { 'new_issue_id' => target_id.to_s })
  end

  # Aufruf aus einer Anfrage (Kontext mit controller, wie ihn der Kern und journal_navigator liefern):
  # nur dann gelten die Rechte von User.current (Q01).
  def move_as!(user, journal, target_id)
    User.current = user
    @listener.controller_journals_edit_post(controller: Object.new, request: Object.new, journal: journal,
                                            params: { 'new_issue_id' => target_id.to_s })
  end

  def capture_log
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    broadcast = Rails.logger.respond_to?(:broadcast_to)
    Rails.logger.broadcast_to(logger) if broadcast
    yield
    [io.string, broadcast]
  ensure
    Rails.logger.stop_broadcasting_to(logger) if broadcast
  end

  # ---- F05: Formular-Hook ohne Hook-Kontext ----------------------------------------------

  test 'F05 Formular-Hook ohne Controller im Kontext liefert eine leere Zeichenkette' do
    assert_equal '', @listener.view_journals_notes_form_after_notes({})
    assert_equal '', @listener.view_journals_notes_form_after_notes(controller: nil, journal: Journal.new)
  end

  # ---- F43: Normalfall ohne Ziel-ID -------------------------------------------------------

  test 'F43 Ohne Ziel-ID wird nichts verschoben, wrong_new_issue_id ist nil, Accessor ist am Journal definiert' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} bleibt")
    assert_no_difference 'Journal.count' do
      assert_nil @listener.controller_journals_edit_post(journal: journal, params: {})
    end
    assert Journal.method_defined?(:wrong_new_issue_id)
    assert_nil journal.wrong_new_issue_id
    assert_equal @source_issue.id, Journal.find(journal.id).journalized_id
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'F43 Leerer String als Ziel-ID gilt als nicht gesetzt (present? falsch)' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} leere ID")
    assert_no_difference 'Journal.count' do
      @listener.controller_journals_edit_post(journal: journal, params: { 'new_issue_id' => '   ' })
    end
    assert_nil journal.wrong_new_issue_id
  end

  test 'F43 Ohne Journal oder ohne Parameter kehrt der Hook still zurueck' do
    assert_nil @listener.controller_journals_edit_post({})
    assert_nil @listener.controller_journals_edit_post(journal: Journal.new)
    assert_nil @listener.controller_journals_edit_post(params: { 'new_issue_id' => '2' })
  end

  # ---- F25/F26/F27: Verschieben, neues Journal -------------------------------------------

  test 'F25 F26 Verschieben legt ein neues Journal im Zielticket an und uebernimmt notes, user_id, created_on' do
    notes = "#{MoveCommentsTestSupport::PREFIX} verschobener Kommentar"
    created = Time.zone.parse('2025-03-04 10:11:12')
    journal = mc_journal(@source_issue, notes, user: User.find(3), created_on: created)
    old_id = journal.id

    move!(journal, ISSUE_TARGET)

    moved = mc_moved_journals(@target_issue, notes)
    assert_equal 1, moved.size
    new_journal = moved.first
    assert_not_equal old_id, new_journal.id
    assert_equal 'Issue', new_journal.journalized_type
    assert_equal ISSUE_TARGET, new_journal.journalized_id
    assert_equal 3, new_journal.user_id
    assert_equal created.to_i, new_journal.created_on.to_i
    assert_equal false, new_journal.private_notes
    assert_nil Journal.find_by(id: old_id)
    assert journal.destroyed?
  end

  test 'F26 Private Kennzeichnung bleibt erhalten; der Systemaufruf ohne Controller prueft keine Rechte im Zielprojekt' do
    notes = "#{MoveCommentsTestSupport::PREFIX} privat"
    journal = mc_journal(@source_issue, notes, private_notes: true)
    move!(journal, 4) # Ticket 4 liegt im privaten Projekt 2; ohne Controller im Kontext (Automatik) wird kein Recht geprueft

    moved = mc_moved_journals(Issue.find(4), notes)
    assert_equal 1, moved.size
    assert moved.first.private_notes
  end

  test 'F27 Neue Journal-ID, updated_on gleich Verschiebezeitpunkt, updated_by leer ohne angemeldeten Benutzer, Reaktionen nicht kopiert' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Zeitstempel"
    created = 3.days.ago.change(usec: 0)
    journal = mc_journal(@source_issue, notes, created_on: created)
    journal.update_columns(updated_by_id: 2)
    Reaction.create!(reactable: journal, user: User.find(3))
    assert_equal 1, Reaction.where(reactable_type: 'Journal', reactable_id: journal.id).count

    move!(journal, ISSUE_TARGET)

    new_journal = mc_moved_journals(@target_issue, notes).first
    assert_nil new_journal.updated_by_id
    assert_operator new_journal.updated_on, :>, new_journal.created_on + 1.day
    assert_in_delta Time.current.to_f, new_journal.updated_on.to_f, 60
    assert_equal 0, Reaction.where(reactable_type: 'Journal', reactable_id: new_journal.id).count
    assert_equal 0, Reaction.where(reactable_type: 'Journal', reactable_id: journal.id).count
  end

  test 'Q14 F25 Die Ziel-ID wird streng als Ganzzahl gelesen: 2abc ist ungueltig und wird nicht mehr als Ticket 2 gelesen' do
    notes = "#{MoveCommentsTestSupport::PREFIX} 2abc"
    journal = mc_journal(@source_issue, notes)
    assert_no_difference 'Journal.count' do
      move!(journal, '2abc')
    end
    assert_empty mc_moved_journals(@target_issue, notes)
    assert_equal '2abc', journal.wrong_new_issue_id
  end

  test 'Q14 Fuehrendes # und Leerraum um die Ziel-ID werden entfernt' do
    ['#2', ' 2 ', ' #2', '# 2', "2\n", 2].each_with_index do |input, i|
      notes = "#{MoveCommentsTestSupport::PREFIX} normalisiert #{i}"
      journal = mc_journal(@source_issue, notes)
      move!(journal, input)
      assert_nil journal.wrong_new_issue_id, "Eingabe #{input.inspect}"
      assert_equal 1, mc_moved_journals(@target_issue, notes).size, "Eingabe #{input.inspect}"
    end
  end

  test 'Q14 Nicht-Zahlen, negative, Dezimal-, Null- und uebergrosse IDs sind ungueltig' do
    ['abc', '-5', '1.5', '0', '#', '##2', '2 3', '0x2', '99999999999999999999999'].each do |bad|
      journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} ungueltig #{bad}")
      assert_no_difference 'Journal.count' do
        move!(journal, bad)
      end
      assert_equal bad, journal.wrong_new_issue_id, "Eingabe #{bad.inspect}"
    end
    assert_empty MoveCommentsTestRecorder.calls
  end

  # ---- Q01: Rechtepruefung im Zielticket (nur bei Aufruf aus einer Anfrage) --------------------

  test 'Q01 Zielticket unsichtbar fuer den Benutzer: wie unbekanntes Ziel, nichts wird verschoben, kein Folge-Hook' do
    dlopper = User.find(3)
    hidden = Issue.find(4) # Projekt 2, privat
    assert_not hidden.visible?(dlopper)
    notes = "#{MoveCommentsTestSupport::PREFIX} unsichtbares Ziel"
    journal = mc_journal(@source_issue, notes, user: dlopper)

    assert_no_difference 'Journal.count' do
      move_as!(dlopper, journal, hidden.id)
    end
    assert_equal hidden.id.to_s, journal.wrong_new_issue_id
    assert_equal @source_issue.id, Journal.find(journal.id).journalized_id
    assert_empty mc_moved_journals(hidden, notes)
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'Q01 Keine Auskunft ueber die Existenz: unsichtbares und unbekanntes Ziel liefern dasselbe Ergebnis' do
    dlopper = User.find(3)
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} Orakel", user: dlopper)
    move_as!(dlopper, journal, 4)
    hidden_result = journal.wrong_new_issue_id
    move_as!(dlopper, journal, 99_999_999)
    assert_equal '4', hidden_result
    assert_equal '99999999', journal.wrong_new_issue_id
  end

  test 'Q01 Sichtbar, aber ohne Recht add_issue_notes im Zielprojekt: nichts wird verschoben' do
    Role.find(2).remove_permission!(:add_issue_notes)
    dlopper = User.find(3)
    assert @target_issue.visible?(dlopper)
    assert_not @target_issue.notes_addable?(dlopper)
    notes = "#{MoveCommentsTestSupport::PREFIX} kein add_issue_notes"
    journal = mc_journal(@source_issue, notes, user: dlopper)

    assert_no_difference 'Journal.count' do
      move_as!(dlopper, journal, ISSUE_TARGET)
    end
    assert_equal ISSUE_TARGET.to_s, journal.wrong_new_issue_id
    assert_empty mc_moved_journals(@target_issue, notes)
  end

  # Vorgabe = Altstand (c250e21): eine private Notiz darf in jedes Ziel, in dem der Benutzer kommentieren darf.
  test 'Q01 Vorgabe (Altstand): Private Notiz wird ohne set_notes_private im Zielprojekt verschoben und bleibt privat' do
    dlopper = User.find(3)
    Role.find(2).add_permission!(:add_issue_notes)
    Role.find(2).remove_permission!(:set_notes_private)
    assert @target_issue.notes_addable?(dlopper)
    assert_not dlopper.allowed_to?(:set_notes_private, @target_issue.project)
    notes = "#{MoveCommentsTestSupport::PREFIX} privat ohne Recht"
    journal = mc_journal(@source_issue, notes, user: dlopper, private_notes: true)

    move_as!(dlopper, journal, ISSUE_TARGET)

    assert_nil journal.wrong_new_issue_id
    moved = mc_moved_journals(@target_issue, notes)
    assert_equal 1, moved.size
    assert moved.first.private_notes, 'die verschobene Notiz bleibt privat'
  end

  test 'N1 Q01 Bestandsinstallation ohne Schluessel require_private_note_permission_on_move: Altstand (kein set_notes_private noetig)' do
    Setting.plugin_redmine_move_comments = { 'show_user_tickets' => '1' }
    Setting.clear_cache
    dlopper = User.find(3)
    Role.find(2).add_permission!(:add_issue_notes)
    Role.find(2).remove_permission!(:set_notes_private)
    notes = "#{MoveCommentsTestSupport::PREFIX} privat Bestand"
    journal = mc_journal(@source_issue, notes, user: dlopper, private_notes: true)

    move_as!(dlopper, journal, ISSUE_TARGET)

    assert_nil journal.wrong_new_issue_id
    assert mc_moved_journals(@target_issue, notes).first.private_notes
  end

  test 'Q01 Mit require_private_note_permission_on_move=1 braucht eine private Notiz set_notes_private im Zielprojekt' do
    mc_settings('require_private_note_permission_on_move' => '1')
    dlopper = User.find(3)
    Role.find(2).add_permission!(:add_issue_notes)
    Role.find(2).remove_permission!(:set_notes_private)
    assert @target_issue.notes_addable?(dlopper)
    assert_not dlopper.allowed_to?(:set_notes_private, @target_issue.project)
    notes = "#{MoveCommentsTestSupport::PREFIX} privat ohne Recht"
    journal = mc_journal(@source_issue, notes, user: dlopper, private_notes: true)

    assert_no_difference 'Journal.count' do
      move_as!(dlopper, journal, ISSUE_TARGET)
    end
    assert_equal ISSUE_TARGET.to_s, journal.wrong_new_issue_id

    Role.find(2).add_permission!(:set_notes_private)
    dlopper = User.find(3) # frisch laden: die Rollen am Benutzer-Objekt sind zwischengespeichert
    journal.wrong_new_issue_id = nil
    move_as!(dlopper, journal, ISSUE_TARGET)
    assert_nil journal.wrong_new_issue_id
    moved = mc_moved_journals(@target_issue, notes)
    assert_equal 1, moved.size
    assert moved.first.private_notes
  end

  test 'Q01 Teil a bleibt mit und ohne Einstellung: ohne add_issue_notes im Ziel wird auch eine private Notiz nicht verschoben' do
    dlopper = User.find(3)
    Role.find(2).remove_permission!(:add_issue_notes)
    dlopper = User.find(3)
    assert_not @target_issue.notes_addable?(dlopper)
    %w[0 1].each do |value|
      mc_settings('require_private_note_permission_on_move' => value)
      journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} privat #{value}", user: dlopper, private_notes: true)
      assert_no_difference 'Journal.count' do
        move_as!(dlopper, journal, ISSUE_TARGET)
      end
      assert_equal ISSUE_TARGET.to_s, journal.wrong_new_issue_id, "Einstellung #{value}"
    end
  end

  test 'Q01 Mit sichtbarem Ziel und Recht add_issue_notes wird verschoben (auch ueber Projektgrenzen)' do
    jsmith = User.find(2)
    Role.find(1).add_permission!(:add_issue_notes)
    target = Issue.find(4) # Projekt 2
    Member.find_or_create_by!(project_id: target.project_id, user_id: jsmith.id) { |m| m.role_ids = [1] }
    target = Issue.find(4)
    assert target.visible?(jsmith)
    assert target.notes_addable?(jsmith)
    notes = "#{MoveCommentsTestSupport::PREFIX} erlaubter Projektwechsel"
    journal = mc_journal(@source_issue, notes, user: jsmith)

    move_as!(jsmith, journal, target.id)

    assert_nil journal.wrong_new_issue_id
    assert_equal 1, mc_moved_journals(target, notes).size
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'Q01 Systemaufruf ohne Controller und ohne Benutzerkontext (mail_handler-Automatik) wird nicht blockiert' do
    hidden = Issue.find(4)
    User.current = User.anonymous
    notes = "#{MoveCommentsTestSupport::PREFIX} Automatik"
    journal = mc_journal(@source_issue, notes, user: User.find(3), private_notes: true)

    move!(journal, hidden.id)

    assert_nil journal.wrong_new_issue_id
    assert_equal 1, mc_moved_journals(hidden, notes).size
  end

  test 'Q01 Auch ein Kontext nur mit request (ohne controller) prueft die Rechte' do
    dlopper = User.find(3)
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} nur request", user: dlopper)
    User.current = dlopper
    @listener.controller_journals_edit_post(request: Object.new, journal: journal, params: { 'new_issue_id' => '4' })
    assert_equal '4', journal.wrong_new_issue_id
  end

  # ---- F28: Anhaenge ---------------------------------------------------------------------

  test 'F28 Anhang-Details werden mit dem Anhang ins Zielticket umgehaengt' do
    notes = "#{MoveCommentsTestSupport::PREFIX} mit Anhang"
    journal = mc_journal(@source_issue, notes)
    attachment, = mc_journal_attachment(journal, 'mc-anhang.txt')
    assert_equal @source_issue, attachment.reload.container

    move!(journal, ISSUE_TARGET)

    attachment.reload
    assert_equal 'Issue', attachment.container_type
    assert_equal ISSUE_TARGET, attachment.container_id
    new_journal = mc_moved_journals(@target_issue, notes).first
    detail = new_journal.details.to_a.find { |d| d.property == 'attachment' }
    assert detail
    assert_equal attachment.id.to_s, detail.prop_key
    assert_equal 'mc-anhang.txt', detail.value
    assert_equal 0, JournalDetail.where(journal_id: journal.id).count
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'F28 Existiert der Anhang nicht mehr, bleibt das Detail am Quell-Journal liegen' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Anhang geloescht"
    journal = mc_journal(@source_issue, notes)
    JournalDetail.create!(journal: journal, property: 'attachment', prop_key: '999999', value: 'weg.txt')

    move!(journal, ISSUE_TARGET)

    new_journal = mc_moved_journals(@target_issue, notes).first
    assert_empty new_journal.details.to_a
    remaining = Journal.find(journal.id)
    assert_equal 1, remaining.details.count
    assert_equal '999999', remaining.details.first.prop_key
  end

  # ---- F29: Quell-Journal ---------------------------------------------------------------

  test 'F29 Ohne Details wird das Quell-Journal zerstoert' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} zerstoert")
    move!(journal, ISSUE_TARGET)
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'F29 Mit weiteren Details bleibt das Quell-Journal bestehen, nur notes wird nil' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Statuswechsel bleibt"
    created = 2.days.ago.change(usec: 0)
    journal = mc_journal(@source_issue, notes, user: User.find(3), private_notes: false, created_on: created)
    JournalDetail.create!(journal: journal, property: 'attr', prop_key: 'status_id', old_value: '1', value: '2')

    move!(journal, ISSUE_TARGET)

    source = Journal.find(journal.id)
    assert_nil source.notes
    assert_equal 1, source.details.count
    assert_equal 3, source.user_id
    assert_equal created.to_i, source.created_on.to_i
    assert_equal false, source.private_notes
    assert_equal @source_issue.id, source.journalized_id
    assert_equal 1, mc_moved_journals(@target_issue, notes).size
  end

  # ---- F32: Folge-Hook -----------------------------------------------------------------

  test 'F32 Nach dem Verschieben wird move_comments_after_journal_move mit Quelle, neuem Journal und Zielticket gerufen' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Folge-Hook"
    journal = mc_journal(@source_issue, notes)

    move!(journal, ISSUE_TARGET)

    call = MoveCommentsTestRecorder.calls.last
    assert call, 'Der Hook move_comments_after_journal_move wurde nicht aufgerufen'
    assert_equal [:new_journal, :source_journal, :target_issue], call.keys.sort
    assert_equal journal.id, call[:source_journal].id
    assert call[:source_journal].destroyed?
    assert_equal @target_issue, call[:target_issue]
    assert_equal notes, call[:new_journal].notes
    assert_equal ISSUE_TARGET, call[:new_journal].journalized_id
    assert_not call.key?(:controller)
    assert_not call.key?(:request)
  end

  # ---- K5b: Hook move_comments_before_source_cleanup --------------------------------------------

  test 'K5b Der Hook before_source_cleanup bekommt genau source_journal, new_journal und target_issue' do
    notes = "#{MoveCommentsTestSupport::PREFIX} vor dem Aufraeumen"
    journal = mc_journal(@source_issue, notes)

    move!(journal, ISSUE_TARGET)

    assert_equal 1, MoveCommentsTestRecorder.before_calls.size
    call = MoveCommentsTestRecorder.before_calls.first
    assert_equal [:new_journal, :source_journal, :target_issue], call.keys.sort
    assert_equal journal.id, call[:source_journal].id
    assert_equal @target_issue, call[:target_issue]
    assert_equal notes, call[:new_journal].notes
    assert_equal ISSUE_TARGET, call[:new_journal].journalized_id
    assert_not call.key?(:controller)
    assert_not call.key?(:request)
  end

  test 'K5b Der Hook feuert vor dem destroy des Quell-Journals, in der Transaktion, vor dem Folge-Hook' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Zeitpunkt"
    journal = mc_journal(@source_issue, notes)
    baseline = ActiveRecord::Base.connection.open_transactions

    move!(journal, ISSUE_TARGET)

    state = MoveCommentsTestRecorder.before_states.first
    assert state[:source_exists], 'Das Quell-Journal muss beim Hook noch existieren'
    assert_equal notes, state[:source_notes]
    assert state[:new_exists]
    assert_operator state[:depth], :>, baseline
    assert_equal %i[before after], MoveCommentsTestRecorder.events
    assert_nil Journal.find_by(id: journal.id)
    assert_predicate MoveCommentsTestRecorder.before_calls.first[:source_journal], :destroyed?
  end

  test 'K5b Der Hook feuert auch, wenn das Quell-Journal bestehen bleibt (Details uebrig, nur Notiz leeren)' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Details bleiben"
    journal = mc_journal(@source_issue, notes)
    JournalDetail.create!(journal: journal, property: 'attr', prop_key: 'status_id', old_value: '1', value: '2')

    move!(journal, ISSUE_TARGET)

    assert_equal 1, MoveCommentsTestRecorder.before_calls.size
    state = MoveCommentsTestRecorder.before_states.first
    assert_equal [true, notes, 1], [state[:source_exists], state[:source_notes], state[:source_details]]
    assert_nil Journal.find(journal.id).notes
  end

  test 'K5b Der Hook sieht die schon umgehaengten Anhaenge und das neu geladene Quell-Journal' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Anhang vor Hook"
    journal = mc_journal(@source_issue, notes)
    attachment, = mc_journal_attachment(journal, 'mc-vor-hook.txt')

    move!(journal, ISSUE_TARGET)

    assert_equal ISSUE_TARGET, attachment.reload.container_id
    # Details des Anhangs sind beim Hook vom Quell-Journal entfernt und am neuen Journal angelegt
    assert_equal 0, MoveCommentsTestRecorder.before_states.first[:source_details]
    assert_equal 1, JournalDetail.where(journal_id: mc_moved_journals(@target_issue, notes).first.id, property: 'attachment').count
  end

  test 'K5b Der Hook feuert nicht, wenn nichts verschoben wird (Ziel gleich Quelle, unbekannt, leer, nicht speicherbar)' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} abgelehnt")
    [ISSUE_SOURCE, 99_999_999, ''].each { |target| move!(journal, target) }
    empty = Journal.new(journalized: @source_issue, user: User.find(2), notes: '')
    empty.save!(validate: false)
    move!(empty, ISSUE_TARGET)

    assert_empty MoveCommentsTestRecorder.before_calls
  end

  test 'K5b Ein Fehler im Listener vor dem Aufraeumen rollt das Verschieben zurueck und wird weitergereicht' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Fehler vor Aufraeumen"
    journal = mc_journal(@source_issue, notes)
    attachment, = mc_journal_attachment(journal, 'mc-rollback-vor.txt')
    MoveCommentsTestRecorder.before_raise_error = true

    assert_raises(RuntimeError) { move!(journal, ISSUE_TARGET) }

    assert_empty mc_moved_journals(@target_issue, notes)
    assert_not_nil Journal.find_by(id: journal.id)
    assert_equal ISSUE_SOURCE, attachment.reload.container_id
    assert_empty MoveCommentsTestRecorder.calls, 'Der Folge-Hook darf nach einem Rollback nicht feuern'
  end

  # ---- F34: Sonderfaelle ohne Pruefung -------------------------------------------------------

  test 'Q02 F34 Ziel gleich Quellticket wird wie ein unbekanntes Ziel behandelt: nichts aendert sich' do
    notes = "#{MoveCommentsTestSupport::PREFIX} gleiches Ticket"
    journal = mc_journal(@source_issue, notes)
    old_id = journal.id
    before = Journal.where(journalized_id: ISSUE_SOURCE, journalized_type: 'Issue').count

    assert_no_difference 'Journal.count' do
      move!(journal, ISSUE_SOURCE)
      move!(journal, "##{ISSUE_SOURCE}")
    end

    assert_equal before, Journal.where(journalized_id: ISSUE_SOURCE, journalized_type: 'Issue').count
    assert_equal old_id, mc_moved_journals(@source_issue, notes).first.id
    assert_equal "##{ISSUE_SOURCE}", journal.wrong_new_issue_id
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'Q02 Ziel gleich Quellticket gilt auch fuer Aufrufe aus einer Anfrage mit allen Rechten' do
    notes = "#{MoveCommentsTestSupport::PREFIX} gleiches Ticket (Anfrage)"
    journal = mc_journal(@source_issue, notes)
    assert_no_difference 'Journal.count' do
      move_as!(User.find(2), journal, ISSUE_SOURCE)
    end
    assert_equal ISSUE_SOURCE.to_s, journal.wrong_new_issue_id
    assert_not_nil Journal.find_by(id: journal.id)
  end

  test 'F34 Systemaufruf ohne Controller: geschlossenes Zielticket und Ticket in privatem Projekt werden ohne Pruefung akzeptiert' do
    closed = Issue.find(8)
    assert closed.closed?
    notes = "#{MoveCommentsTestSupport::PREFIX} geschlossen"
    move!(mc_journal(@source_issue, notes), closed.id)
    assert_equal 1, mc_moved_journals(closed, notes).size

    private_project_issue = Issue.find(6)
    assert_not private_project_issue.project.is_public?
    notes2 = "#{MoveCommentsTestSupport::PREFIX} privates Projekt"
    move!(mc_journal(@source_issue, notes2), private_project_issue.id)
    assert_equal 1, mc_moved_journals(private_project_issue, notes2).size
  end

  # ---- F35: Nebenwirkungen des Kerns --------------------------------------------------------

  # Vorgabe = Altstand (c250e21): Das neue Journal ist fuer den Kern ein neuer Kommentar im Zielticket.
  test 'F35 Vorgabe (Altstand): Das Verschieben benachrichtigt wie ein neuer Kommentar, auch den Zugewiesenen des Zieltickets' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Benachrichtigung"
    journal = mc_journal(@source_issue, notes)
    ActionMailer::Base.deliveries.clear

    with_settings notified_events: %w[issue_updated] do
      move!(journal, ISSUE_TARGET)
    end

    mails = ActionMailer::Base.deliveries
    assert_operator mails.size, :>=, 1
    recipients = mails.flat_map { |m| Array(m.to) + Array(m.cc) + Array(m.bcc) }
    assert_includes recipients, User.find(3).mail # dem Zielticket 2 zugewiesen
    assert_equal 1, mc_moved_journals(@target_issue, notes).size
  end

  test 'N1 F35 Bestandsinstallation ohne Schluessel suppress_move_notifications: Verhalten des Altstands (Benachrichtigung)' do
    Setting.plugin_redmine_move_comments = { 'show_user_tickets' => '1' }
    Setting.clear_cache
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} ohne Schluessel")
    ActionMailer::Base.deliveries.clear

    with_settings notified_events: %w[issue_updated] do
      move!(journal, ISSUE_TARGET)
    end

    assert_operator ActionMailer::Base.deliveries.size, :>=, 1
  end

  test 'Q05 F35 Mit suppress_move_notifications=1 loest das Verschieben keine Benachrichtigung zum Zielticket aus' do
    mc_settings('suppress_move_notifications' => '1')
    notes = "#{MoveCommentsTestSupport::PREFIX} Benachrichtigung"
    journal = mc_journal(@source_issue, notes)
    ActionMailer::Base.deliveries.clear

    with_settings notified_events: %w[issue_updated] do
      move!(journal, ISSUE_TARGET)
    end

    assert_empty ActionMailer::Base.deliveries.map(&:subject)
    assert_equal 1, mc_moved_journals(@target_issue, notes).size
  end

  test 'Q05 Gegenprobe: Ein regulaerer neuer Kommentar im Zielticket benachrichtigt mit denselben Einstellungen' do
    notes = "#{MoveCommentsTestSupport::PREFIX} regulaer"
    ActionMailer::Base.deliveries.clear

    with_settings notified_events: %w[issue_updated] do
      Journal.create!(journalized: @target_issue, user: User.find(2), notes: notes)
    end

    mails = ActionMailer::Base.deliveries
    assert_operator mails.size, :>=, 1
    recipients = mails.flat_map { |m| Array(m.to) + Array(m.cc) + Array(m.bcc) }
    assert_includes recipients, User.find(3).mail # dem Zielticket 2 zugewiesen
  end

  test 'F35 Der Kommentarautor wird als Beobachter des Zieltickets eingetragen (add_watcher des Kerns)' do
    target = Issue.find(7)
    Watcher.where(watchable_type: 'Issue', watchable_id: target.id).delete_all
    mc_grant_note_permissions
    Role.find(1).add_permission!(:add_issue_watchers)
    author = User.find(2)
    author.pref.auto_watch_on = %w[issue_contributed_to]
    author.pref.save!
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} Beobachter", user: author)
    assert_not Issue.find(target.id).watched_by?(author)

    move!(journal, target.id)

    assert Issue.find(target.id).watched_by?(author)
  end

  # ---- F36 / Q04: Spur des Verschiebens ------------------------------------------------------

  test 'Q04 F36 Kein Verschiebe-Journal und keine neuen Details; eine Logzeile mit IDs, ohne Kommentartext' do
    notes = "#{MoveCommentsTestSupport::PREFIX} still"
    journal = mc_journal(@source_issue, notes)
    journals_before = Journal.count
    details_before = JournalDetail.count
    max_id = Journal.maximum(:id)
    old_id = journal.id

    log, captured = capture_log { move_as!(User.find(2), journal, ISSUE_TARGET) }

    assert_equal journals_before, Journal.count # eines weg, eines neu, sonst nichts
    assert_equal details_before, JournalDetail.count
    created = Journal.where('id > ?', max_id).to_a
    assert_equal [notes], created.map(&:notes)
    if captured
      # Zeilen des Plugins; der Kern protokolliert bei der Vorgabe (Benachrichtigung, Altstand) auch den Mailtext
      lines = log.lines.select { |l| l.start_with?("#{RedmineMoveComments::LOG_PREFIX} Journal #") }
      assert_equal 1, lines.size, lines.inspect
      assert_equal "[redmine_move_comments] Journal ##{old_id} of issue ##{ISSUE_SOURCE} moved to issue ##{ISSUE_TARGET} " \
                   "as journal ##{created.first.id} by user #2", lines.first.strip
      assert_not_includes lines.first, notes # die SQL-Zeilen des Debug-Logs sind nicht Teil der Plugin-Zeile
    end
  end

  test 'Q04 Das Zielticket erhaelt ein neues updated_on, das Quellticket nicht' do
    @target_issue.update_columns(updated_on: 10.days.ago)
    @source_issue.update_columns(updated_on: 10.days.ago)
    source_before = @source_issue.reload.updated_on
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} updated_on")

    move!(journal, ISSUE_TARGET)

    assert_in_delta Time.current.to_f, @target_issue.reload.updated_on.to_f, 60
    assert_equal source_before.to_i, @source_issue.reload.updated_on.to_i
  end

  test 'Q04 Der angemeldete Benutzer wird als updated_by des neuen Journals festgehalten' do
    notes = "#{MoveCommentsTestSupport::PREFIX} wer"
    journal = mc_journal(@source_issue, notes, user: User.find(3))
    move_as!(User.find(2), journal, ISSUE_TARGET)
    new_journal = mc_moved_journals(@target_issue, notes).first
    assert_equal 2, new_journal.updated_by_id
    assert_equal 3, new_journal.user_id # Autor bleibt der Originalautor
  end

  test 'Q04 Ohne angemeldeten Benutzer (Automatik) bleibt updated_by leer, das Zielticket wird trotzdem aktualisiert' do
    @target_issue.update_columns(updated_on: 10.days.ago)
    notes = "#{MoveCommentsTestSupport::PREFIX} Automatik ohne Benutzer"
    User.current = User.anonymous
    move!(mc_journal(@source_issue, notes), ISSUE_TARGET)
    assert_nil mc_moved_journals(@target_issue, notes).first.updated_by_id
    assert_in_delta Time.current.to_f, @target_issue.reload.updated_on.to_f, 60
  end

  # ---- F38: ungueltige Ziel-ID ----------------------------------------------------------------

  test 'F38 Ungueltige Ziel-IDs werden gemerkt, nichts wird verschoben, kein Folge-Hook' do
    ['99999999', 'abc', '2abc', '-5'].each do |bad|
      notes = "#{MoveCommentsTestSupport::PREFIX} falsche ID #{bad}"
      journal = mc_journal(@source_issue, notes)
      assert_no_difference 'Journal.count' do
        move!(journal, bad)
      end
      assert_equal bad, journal.wrong_new_issue_id, "ID #{bad.inspect}"
      assert_equal @source_issue.id, Journal.find(journal.id).journalized_id
      assert_equal notes, Journal.find(journal.id).notes
    end
    assert_empty MoveCommentsTestRecorder.calls
  end

  # ---- F39 / Q07: neues Journal nicht speicherbar ---------------------------------------------

  test 'Q07 F39 Leere Notiz: nichts wird verschoben, Fehler wird gemeldet (wrong_new_issue_id), kein Folge-Hook, Logzeile mit IDs' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} wird geleert")
    journal.update_columns(notes: '')

    log, captured = capture_log do
      assert_no_difference 'Journal.count' do
        assert_nil move!(journal, ISSUE_TARGET)
      end
    end
    assert_equal ISSUE_TARGET.to_s, journal.wrong_new_issue_id
    assert_not_nil Journal.find_by(id: journal.id)
    assert_empty MoveCommentsTestRecorder.calls
    if captured
      lines = log.lines.select { |l| l.start_with?(RedmineMoveComments::LOG_PREFIX) }
      assert_equal 1, lines.size, lines.inspect
      assert_includes lines.first, "Journal ##{journal.id} was not moved to issue ##{ISSUE_TARGET}"
    end
  end

  test 'Q07 Bei nicht gespeichertem neuen Journal wird auch mit redirect_after_move nicht weitergeleitet' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} leer mit Weiterleitung")
    journal.update_columns(notes: '')

    move!(journal, ISSUE_TARGET)

    assert_not journal.respond_to?(:moved_to_issue_id) && journal.moved_to_issue_id.present?
    assert_equal ISSUE_TARGET.to_s, journal.wrong_new_issue_id
  end

  # ---- Q06: Ergebnis des Verschiebens ---------------------------------------------------------

  test 'Q06 Bei Erfolg liefert der Hook das neue Journal im Zielticket zurueck' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Rueckgabe"
    journal = mc_journal(@source_issue, notes)

    result = move!(journal, ISSUE_TARGET)

    assert_kind_of Journal, result
    assert_equal mc_moved_journals(@target_issue, notes).first, result
    assert_equal result.id, MoveCommentsTestRecorder.calls.first[:new_journal].id
  end

  test 'Q06 Ohne Verschiebewunsch, bei ungueltigem Ziel und bei Ziel gleich Quelle ist die Rueckgabe nil' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} nil")
    assert_nil move!(journal, '')
    assert_nil move!(journal, 'abc')
    assert_nil move!(journal, ISSUE_SOURCE)
    assert_nil move!(journal, 99_999_999)
  end

  test 'Q06 Der Vertrag bleibt: Erfolgskriterium der Konsumenten und Hook-Kontext sind unveraendert' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Vertrag"
    journal = mc_journal(@source_issue, notes)
    result = move!(journal, ISSUE_TARGET)
    remaining = Journal.find_by(id: journal.id)
    assert(remaining.nil? || remaining.notes.blank?)
    assert_equal [:new_journal, :source_journal, :target_issue], MoveCommentsTestRecorder.calls.first.keys.sort
    assert_equal @target_issue, MoveCommentsTestRecorder.calls.first[:target_issue]
    assert_equal result, MoveCommentsTestRecorder.calls.first[:new_journal]
    assert_nil journal.wrong_new_issue_id
  end

  test 'F39 Bei leerer Notiz werden auch Anhaenge nicht umgehaengt' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} Anhang ohne Text")
    attachment, = mc_journal_attachment(journal, 'mc-bleibt.txt')
    journal.update_columns(notes: '')

    move!(journal, ISSUE_TARGET)

    assert_equal ISSUE_SOURCE, attachment.reload.container_id
    assert_equal 1, JournalDetail.where(journal_id: journal.id).count
    assert_empty MoveCommentsTestRecorder.calls
  end

  # ---- F40 / Q03: Transaktion um das Verschieben ----------------------------------------------

  test 'Q03 F40 Fehler beim Umhaengen eines Anhangs: alles wird zurueckgerollt, kein Teilzustand, kein Folge-Hook' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Teilzustand"
    journal = mc_journal(@source_issue, notes)
    attachment, = mc_journal_attachment(journal, 'mc-teil.txt')
    journals_before = Journal.count
    details_before = JournalDetail.count

    JournalDetail.stub(:create!, ->(*_args, **_kw) { raise 'simulierter Fehler beim Anlegen des Details' }) do
      assert_raises(RuntimeError) { move!(journal, ISSUE_TARGET) }
    end

    # Weder neues Journal im Ziel noch umgehaengter Anhang: der Zustand ist wie vor dem Verschieben
    assert_empty mc_moved_journals(@target_issue, notes)
    assert_equal journals_before, Journal.count
    assert_equal details_before, JournalDetail.count
    assert_not_nil Journal.find_by(id: journal.id)
    assert_equal ISSUE_SOURCE, attachment.reload.container_id
    assert_equal 1, JournalDetail.where(journal_id: journal.id, property: 'attachment').count
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'Q03 Fehler beim Aufraeumen des Quell-Journals rollt auch das neue Journal und die Anhaenge zurueck' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Aufraeumen scheitert"
    journal = mc_journal(@source_issue, notes)
    attachment, = mc_journal_attachment(journal, 'mc-aufraeumen.txt')
    journals_before = Journal.count

    # als letzter Schritt wird das (nun detailfreie) Quell-Journal zerstoert: das schlaegt hier fehl
    journal.define_singleton_method(:destroy) { raise 'simulierter Fehler beim Zerstoeren' }

    assert_raises(RuntimeError) { move!(journal, ISSUE_TARGET) }

    assert_equal journals_before, Journal.count
    assert_empty mc_moved_journals(@target_issue, notes)
    assert_equal ISSUE_SOURCE, attachment.reload.container_id
    assert_equal 1, JournalDetail.where(journal_id: journal.id, property: 'attachment').count
    assert_empty MoveCommentsTestRecorder.calls
  end

  test 'Q03 Der Folge-Hook wird erst nach dem Commit gerufen (keine offene Transaktion des Verschiebens mehr)' do
    notes = "#{MoveCommentsTestSupport::PREFIX} nach Commit"
    journal = mc_journal(@source_issue, notes)
    baseline = ActiveRecord::Base.connection.open_transactions

    move!(journal, ISSUE_TARGET)

    assert_equal [baseline], MoveCommentsTestRecorder.depths
    assert_equal 1, mc_moved_journals(@target_issue, notes).size
    assert_nil Journal.find_by(id: journal.id)
  end

  test 'Q03 Ein Anhang, der nicht zum Quellticket gehoert, wird nicht umgehaengt' do
    notes = "#{MoveCommentsTestSupport::PREFIX} fremder Anhang"
    journal = mc_journal(@source_issue, notes)
    foreign_issue = Issue.find(3)
    attachment, detail = mc_journal_attachment(journal, 'mc-fremd.txt')
    attachment.update_columns(container_id: foreign_issue.id)

    move!(journal, ISSUE_TARGET)

    assert_equal foreign_issue.id, attachment.reload.container_id
    assert_equal 'Issue', attachment.container_type
    new_journal = mc_moved_journals(@target_issue, notes).first
    assert_empty new_journal.details.to_a
    # das Detail bleibt am Quell-Journal, das deshalb nur geleert wird
    assert_equal journal.id, detail.reload.journal_id
    assert_nil Journal.find(journal.id).notes
  end

  test 'F40 Ein Fehler im Listener von move_comments_after_journal_move bricht nach dem (bereits festgeschriebenen) Verschieben ab' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Listener-Fehler"
    journal = mc_journal(@source_issue, notes)
    MoveCommentsTestRecorder.raise_error = true

    assert_raises(RuntimeError) { move!(journal, ISSUE_TARGET) }

    assert_equal 1, MoveCommentsTestRecorder.calls.size
    assert_equal 1, mc_moved_journals(@target_issue, notes).size
    assert_nil Journal.find_by(id: journal.id)
  end

  # ---- F42: Aufruf aus fremdem Code -----------------------------------------------------------

  test 'F42 Aufruf ueber Redmine::Hook.call_hook ohne Controller verschiebt, ohne das Journal zu bearbeiten' do
    notes = "#{MoveCommentsTestSupport::PREFIX} fremder Aufrufer"
    journal = mc_journal(@source_issue, notes)
    journal.update_columns(updated_by_id: nil)

    Redmine::Hook.call_hook(:controller_journals_edit_post,
                            journal: journal, params: { 'new_issue_id' => ISSUE_TARGET.to_s })

    assert_equal 1, mc_moved_journals(@target_issue, notes).size
    assert_nil Journal.find_by(id: journal.id)
    assert_nil mc_moved_journals(@target_issue, notes).first.updated_by_id
  end

  test 'F42 Parameter duerfen auch ActionController::Parameters sein (Schluessel als String)' do
    notes = "#{MoveCommentsTestSupport::PREFIX} Parameters"
    journal = mc_journal(@source_issue, notes)
    @listener.controller_journals_edit_post(journal: journal,
                                            params:  ActionController::Parameters.new('new_issue_id' => ISSUE_TARGET.to_s))
    assert_equal 1, mc_moved_journals(@target_issue, notes).size
  end

  # ---- F37/F38: View-Hook am Ende der JS-Antwort (mit Attrappe als Controller) -----------------

  class FakeController
    attr_reader :rendered

    # Wie der Routen-Helfer des echten Controllers (Q09); mit relative_url_root kaeme das Praefix davor
    def issue_path(id)
      "/issues/#{id}"
    end

    def render_to_string(options)
      @rendered = options
      "PARTIAL #{options[:partial]} #{options[:locals][:wrong_new_issue_id]}"
    end
  end

  test 'F37 Mit redirect_after_move=1 liefert der JS-Hook window.location auf das Zielticket' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} Weiterleitung")
    move!(journal, ISSUE_TARGET)
    assert_equal ISSUE_TARGET, journal.moved_to_issue_id

    out = @listener.view_journals_update_js_bottom(journal: journal, controller: FakeController.new)
    assert_equal %(window.location = "/issues/#{ISSUE_TARGET}";), out
  end

  test 'F37 Mit redirect_after_move=0 (Vorgabe) gibt es keine Weiterleitung und keine Ausgabe' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} ohne Weiterleitung")
    move!(journal, ISSUE_TARGET)
    assert_nil @listener.view_journals_update_js_bottom(journal: journal, controller: FakeController.new)
  end

  test 'F37 Ohne Verschieben (keine ID, ungueltige ID) keine Weiterleitung' do
    mc_settings('redirect_after_move' => '1')
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} nichts")
    move!(journal, '99999999')
    out = @listener.view_journals_update_js_bottom(journal: journal, controller: FakeController.new)
    assert_no_match(/window\.location/, out.to_s)
  end

  test 'F38 Bei ungueltiger ID rendert der JS-Hook das Fehler-Partial mit der falschen ID' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} Fehleranzeige")
    move!(journal, 'xyz')
    controller = FakeController.new

    out = @listener.view_journals_update_js_bottom(journal: journal, controller: controller)

    assert_equal 'PARTIAL notes_error xyz', out
    assert_equal 'notes_error', controller.rendered[:partial]
    assert_equal journal.id, controller.rendered[:locals][:journal_id] # Q27: Anker fuer den Hinweis
  end

  test 'F43 Ohne Fehler und ohne Weiterleitung liefert der JS-Hook nil (keine Ausgabe)' do
    journal = mc_journal(@source_issue, "#{MoveCommentsTestSupport::PREFIX} normal")
    @listener.controller_journals_edit_post(journal: journal, params: {})
    assert_nil @listener.view_journals_update_js_bottom(journal: journal, controller: FakeController.new)
    assert_nil @listener.view_journals_update_js_bottom(journal: journal)
    assert_nil @listener.view_journals_update_js_bottom({})
  end
end
