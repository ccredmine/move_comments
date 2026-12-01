# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# K5b/K6a: move_comments greift nicht mehr auf Daten der Nachbar-Plugins zu. Das Umhaengen machen deren Listener
# (sendmail: move_comments_before_source_cleanup, mail_handler: move_comments_after_journal_move). Im Code stehen
# nur noch die Pruefungen: RedmineSendmailDispatch/Listener-Name in SendmailCheck (Logwarnung, K5b) und
# MailHandlerCompat (Kompat-Pfad, K5a).
class NeighbourConstantsTest < MoveCommentsUnitTestCase
  PLUGIN_ROOT = File.expand_path('../..', __dir__)
  NEIGHBOUR = /RedmineSendmail|MailHandler/
  ALLOWED = {
    'lib/redmine_move_comments/sendmail_check.rb' => /RedmineSendmail/,
    'lib/redmine_move_comments/mail_handler_compat.rb' => /MailHandler/,
    'lib/redmine_move_comments/hooks/plugins_loaded_hook.rb' => /MailHandler/,
    'app/views_compat/issues/_mail_handler_info.html.erb' => /MailHandler/
  }.freeze

  def code_lines(file)
    File.readlines(file, chomp: true).reject { |line| line.strip.start_with?('#') }
  end

  test 'K6a In lib und app stehen ausser den Pruefungen keine Konstanten der Nachbar-Plugins (nur Code, keine Kommentare)' do
    files = Dir[File.join(PLUGIN_ROOT, '{lib,app}/**/*')].select { |f| File.file?(f) }
    offenders = files.flat_map do |file|
      relative = file.sub("#{PLUGIN_ROOT}/", '')
      allowed = ALLOWED[relative]
      code_lines(file).grep(NEIGHBOUR).reject { |line| allowed && line.match?(allowed) }.map { |line| "#{relative}: #{line.strip}" }
    end
    assert_empty offenders
  end

  test 'K5b Der Umhaengeblock fuer RedmineSendmailDispatch und MailHandlerJournalMail ist aus move_comments_hooks.rb entfernt' do
    source = code_lines(File.join(PLUGIN_ROOT, 'lib/move_comments_hooks.rb')).join("\n")
    assert_not_includes source, 'update_all'
    assert_not_includes source, 'RedmineSendmailDispatch'
    assert_not_includes source, 'MailHandlerJournalMail'
    assert_not_includes MoveCommentsHooks.private_instance_methods(false), :relink_sendmail_dispatches
    assert_not_includes MoveCommentsHooks.private_instance_methods(false), :relink_mail_handler_marker
  end
end
