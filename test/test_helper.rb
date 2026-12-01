# frozen_string_literal: true

# Laedt Redmines Test-Helfer; die Plugin-Tests laufen mit
#   bundle exec rake redmine:plugins:test NAME=redmine_move_comments RAILS_ENV=test
# bzw. ueber test-env/scripts/test-variant.sh (siehe test/README-Kopf in der Testmap).
require File.expand_path('../../../test/test_helper', __dir__)

require 'minitest/mock'

# Die Plugin-Tests duerfen nie Mails verschicken: nur der Test-Zustellweg (ActionMailer::Base.deliveries).
ActionMailer::Base.delivery_method = :test
ActionMailer::Base.perform_deliveries = true

# Gemeinsame Hilfen der Bestandstests von redmine_move_comments (Teilaufgabe 1, serverseitig).
# Die Tests halten das Verhalten des UNVERAENDERTEN Plugin-Codes (c250e21) fest, auch wo es
# fehlerhaft ist. Solche Stellen tragen im Testnamen oder Kommentar die Kennung Qxx und den
# Hinweis "Altverhalten, wird mit der Fehlerkorrektur angepasst".
#
# Alle Daten sind synthetisch (Redmine-Fixtures plus Texte mit dem Praefix [redmine_move_comments]).
module MoveCommentsTestSupport
  PREFIX = '[redmine_move_comments]'
  SETTING_DEFAULTS = {
    'show_user_tickets'      => '0',
    'enable_ticket_search'   => '0',
    'show_owned_tickets'     => '0',
    'show_commented_tickets' => '1',
    'show_project_info'      => '0',
    'redirect_after_move'    => '0',
    'suppress_move_notifications' => '0',
    'require_private_note_permission_on_move' => '0'
  }.freeze

  def self.included(base)
    base.setup do
      ActionMailer::Base.deliveries.clear
      User.current = nil
      Setting.clear_cache
      MoveCommentsTestRecorder.calls = []
      MoveCommentsTestRecorder.depths = []
      MoveCommentsTestRecorder.raise_error = false
      MoveCommentsTestRecorder.before_calls = []
      MoveCommentsTestRecorder.before_states = []
      MoveCommentsTestRecorder.before_raise_error = false
      MoveCommentsTestRecorder.events = []
    end
    base.teardown do
      MoveCommentsTestRecorder.raise_error = false
      MoveCommentsTestRecorder.before_raise_error = false
      Setting.clear_cache
      User.current = nil
      ActionMailer::Base.deliveries.clear
    end
  end

  # Plugin-Einstellungen setzen (nur die Schluessel, die der Aufrufer nennt; Rest = Vorgabe aus init.rb).
  def mc_settings(overrides = {})
    Setting.plugin_redmine_move_comments = SETTING_DEFAULTS.merge(overrides.transform_keys(&:to_s))
    Setting.clear_cache
    Setting.plugin_redmine_move_comments
  end

  # Rechte fuer Kommentar-Bearbeitung (Fixture-Rollen haben sie nicht): Manager darf alle, Developer nur eigene.
  def mc_grant_note_permissions
    Role.find(1).add_permission!(:edit_issue_notes)
    Role.find(1).add_permission!(:edit_own_issue_notes)
    Role.find(2).add_permission!(:edit_own_issue_notes)
  end

  # Kommentar (Journal mit Notiz) anlegen; die Kern-Benachrichtigung zum Anlegen gehoert nicht zum Test.
  def mc_journal(issue, notes, user: User.find(2), private_notes: false, created_on: nil)
    journal = Journal.new(journalized: issue, user: user, notes: notes, private_notes: private_notes)
    journal.created_on = created_on if created_on
    journal.save!
    ActionMailer::Base.deliveries.clear
    # Mit redmine_comment_pdftopng liest ein after_commit am Journal `details` und laesst die (leere) Liste am
    # Objekt geladen. Details, die der Test danach in der Datenbank anlegt, kennt das Objekt dann nicht, und
    # der Hook (liest source_journal.details) haengt nichts um. Darum die Assoziation hier verwerfen.
    journal.details.reset
    journal
  end

  # Datei-Anhang an ein Ticket haengen und ein JournalDetail "attachment" am Journal anlegen
  # (so entsteht der Anhang beim Kommentieren im Kern).
  def mc_journal_attachment(journal, filename, content = 'synthetischer Inhalt')
    set_tmp_attachments_directory
    att = Attachment.new(file:   mock_file_with_options(original_filename: filename, content_type: 'text/plain',
                                                        content: content, size: content.bytesize),
                         author: User.find(2))
    att.container = journal.journalized
    att.save!
    detail = JournalDetail.create!(journal: journal, property: 'attachment', prop_key: att.id.to_s, value: filename)
    journal.details.reset # das Objekt soll das neue Detail kennen, auch wenn `details` schon geladen war
    [att, detail]
  end

  # Der Hook des Plugins ist ein Listener; direkter Aufruf wie im Kern (ohne Controller).
  def mc_listener
    Redmine::Hook.hook_listeners(:controller_journals_edit_post).find { |l| l.instance_of?(::MoveCommentsHooks) }
  end

  # K5b: Ob der installierte sendmail die Versandprotokoll-Zeilen beim Verschieben selbst umhaengt (neuer Stand:
  # Listener RedmineSendmail::Hooks::MoveHook auf move_comments_before_source_cleanup). Der alte Stand (A) tut das
  # nicht; dort gehen die Zeilen mit dem Quell-Journal verloren (before_destroy des Nachbarn).
  def mc_sendmail_relinks?
    return false unless defined?(RedmineSendmail::Hooks::MoveHook)

    Redmine::Hook.hook_listeners(:move_comments_before_source_cleanup).any? do |listener|
      listener.instance_of?(RedmineSendmail::Hooks::MoveHook)
    end
  end

  # K5b, alter sendmail: Die Zeile ist nach dem Zerstoeren des Quell-Journals dem Kommentar nicht mehr
  # zugeordnet (geloescht oder journal_id NULL, je nach Stand der Datenbank), sie zeigt nie auf das neue Journal.
  def mc_dispatch_detached?(dispatch_id)
    row = RedmineSendmailDispatch.find_by(id: dispatch_id)
    row.nil? || row.journal_id.nil?
  end

  # Antworten auf Bearbeiten-Anfragen sind JavaScript mit eingebettetem, escaptem HTML;
  # fuer Inhaltspruefungen wird das Escaping der JS-Zeichenkette zurueckgenommen.
  def mc_unescape_js(text)
    text.to_s.gsub('\\n', "\n").gsub('\\"', '"').gsub("\\'", "'").gsub('\\/', '/').gsub('\\\\', '\\')
  end

  # Zugriff auf das (noch ungeloeschte) Journal nach einem Verschieben
  def mc_moved_journals(target_issue, notes)
    Journal.where(journalized_id: target_issue.id, journalized_type: 'Issue', notes: notes).order(:id).to_a
  end
end

# Hook-Empfaenger, der die Aufrufe von :move_comments_after_journal_move (F32) mitschreibt.
# Mit raise_error = true wirft er einen Fehler (F40: Listener-Fehler nach dem Verschieben).
class MoveCommentsTestRecorder < Redmine::Hook::Listener
  class << self
    attr_accessor :calls, :raise_error, :depths, :before_calls, :before_states, :before_raise_error, :events
  end
  self.calls = []
  self.depths = []
  self.raise_error = false
  self.before_calls = []
  self.before_states = []
  self.before_raise_error = false
  self.events = []

  # K5b: Hook move_comments_before_source_cleanup. Haelt den Zustand im Aufrufmoment fest (Quell-Journal noch in
  # der Datenbank, Notiz, Zahl der Details, neues Journal gespeichert, Tiefe der offenen Transaktionen).
  def move_comments_before_source_cleanup(context = {})
    source = context[:source_journal]
    new_journal = context[:new_journal]
    self.class.before_calls << context
    self.class.events << :before
    self.class.before_states << {
      source_exists:  Journal.exists?(source.id),
      source_notes:   Journal.where(id: source.id).pick(:notes),
      source_details: JournalDetail.where(journal_id: source.id).count,
      new_exists:     new_journal.persisted? && Journal.exists?(new_journal.id),
      depth:          ActiveRecord::Base.connection.open_transactions
    }
    raise 'MoveCommentsTestRecorder: simulierter Fehler vor dem Aufraeumen' if self.class.before_raise_error

    nil
  end

  def move_comments_after_journal_move(context = {})
    self.class.calls << context
    self.class.events << :after
    # Tiefe der offenen Transaktionen beim Aufruf (Q03: der Hook laeuft nach dem Commit)
    self.class.depths << ActiveRecord::Base.connection.open_transactions
    raise 'MoveCommentsTestRecorder: simulierter Listener-Fehler' if self.class.raise_error

    nil
  end
end

class MoveCommentsUnitTestCase < ActiveSupport::TestCase
  include MoveCommentsTestSupport

  fixtures :projects, :users, :email_addresses, :user_preferences, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations,
           :journals, :journal_details, :workflows, :versions, :issue_categories, :custom_fields,
           :custom_fields_projects, :custom_fields_trackers, :custom_values, :attachments, :watchers
end

class MoveCommentsFunctionalTestCase < Redmine::ControllerTest
  include MoveCommentsTestSupport

  fixtures :projects, :users, :email_addresses, :user_preferences, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations,
           :journals, :journal_details, :workflows, :versions, :issue_categories, :custom_fields,
           :custom_fields_projects, :custom_fields_trackers, :custom_values, :attachments, :watchers
end

class MoveCommentsIntegrationTestCase < Redmine::IntegrationTest
  include MoveCommentsTestSupport

  fixtures :projects, :users, :email_addresses, :user_preferences, :roles, :members, :member_roles,
           :enabled_modules, :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations,
           :journals, :journal_details, :workflows, :versions, :issue_categories, :custom_fields,
           :custom_fields_projects, :custom_fields_trackers, :custom_values, :attachments, :watchers
end
