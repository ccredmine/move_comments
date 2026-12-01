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
    'show_user_tickets' => '0',
    'enable_ticket_search' => '0',
    'show_owned_tickets' => '0',
    'show_commented_tickets' => '1',
    'show_project_info' => '0',
    'redirect_after_move' => '0'
  }.freeze

  def self.included(base)
    base.setup do
      ActionMailer::Base.deliveries.clear
      User.current = nil
      Setting.clear_cache
      MoveCommentsTestRecorder.calls = []
      MoveCommentsTestRecorder.raise_error = false
    end
    base.teardown do
      MoveCommentsTestRecorder.raise_error = false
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
    journal
  end

  # Datei-Anhang an ein Ticket haengen und ein JournalDetail "attachment" am Journal anlegen
  # (so entsteht der Anhang beim Kommentieren im Kern).
  def mc_journal_attachment(journal, filename, content = 'synthetischer Inhalt')
    set_tmp_attachments_directory
    att = Attachment.new(file: mock_file_with_options(original_filename: filename, content_type: 'text/plain',
                                                      content: content, size: content.bytesize),
                         author: User.find(2))
    att.container = journal.journalized
    att.save!
    detail = JournalDetail.create!(journal: journal, property: 'attachment', prop_key: att.id.to_s, value: filename)
    [att, detail]
  end

  # Der Hook des Plugins ist ein Listener; direkter Aufruf wie im Kern (ohne Controller).
  def mc_listener
    Redmine::Hook.hook_listeners(:controller_journals_edit_post).find { |l| l.class.name == 'MoveCommentsHooks' }
  end

  # Q24 (Altverhalten): Die Routen /move_comments_search/* stehen in init.rb in einem eigenen
  # `RedmineApp::Application.routes.draw` und fehlen je nach Ladereihenfolge in der Routentabelle.
  # Controller-Tests (F10 bis F16) brauchen sie; dieser Helfer stellt sie bereit, falls sie fehlen.
  # Q24: wird mit der Routen-Korrektur (config/routes.rb) entfernt.
  def mc_ensure_search_routes
    return if mc_search_routes_present?

    Rails.application.routes.disable_clear_and_finalize = true
    Rails.application.routes.draw do
      get 'move_comments_search/issues', to: 'move_comments_search#issues'
      get 'move_comments_search/check_issue_project', to: 'move_comments_search#check_issue_project'
    end
    # Der Formatter hat seine Routenliste ggf. schon zwischengespeichert (URL-Erzeugung im Test)
    Rails.application.routes.formatter.clear
  ensure
    Rails.application.routes.disable_clear_and_finalize = false
  end

  def mc_search_routes_present?
    MoveCommentsTestSupport.search_routes_present?
  end

  def self.search_routes_present?
    Rails.application.routes.recognize_path('/move_comments_search/issues', method: :get)
    true
  rescue ActionController::RoutingError
    false
  end

  # Routenzustand unmittelbar nach dem Laden der Anwendung, bevor ein Test den Helfer
  # mc_ensure_search_routes benutzt hat (Q24: Grundlage des Routen-Tests).
  SEARCH_ROUTES_AT_LOAD = search_routes_present?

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
    attr_accessor :calls, :raise_error
  end
  self.calls = []
  self.raise_error = false

  def move_comments_after_journal_move(context = {})
    self.class.calls << context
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
