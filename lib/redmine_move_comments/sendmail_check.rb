# frozen_string_literal: true

module RedmineMoveComments
  # K5b, Mischbetrieb mit dem ALTEN redmine_sendmail (Stand A): Dessen Versandprotokoll-Zeilen werden beim
  # Verschieben nicht umgehaengt, weil dem alten Stand der Listener auf :move_comments_before_source_cleanup
  # fehlt. Beim Zerstoeren des Quell-Journals verlieren die Zeilen deshalb ihre Zuordnung (before_destroy des
  # Nachbarn); bleibt das Quell-Journal bestehen, haengen sie weiter am Quell-Journal. Das Verschieben selbst
  # bricht nicht ab. Diese Pruefung schreibt vor dem Aufraeumen nur eine Logwarnung, damit der Verlust im Log
  # nachvollziehbar ist. Sie entfaellt, sobald der alte sendmail nirgends mehr laeuft.
  #
  # Der Nachbar wird nur auf Vorhandensein geprueft (Konstante RedmineSendmailDispatch, Listener-Klassenname);
  # es wird nichts an seinen Daten geaendert.
  module SendmailCheck
    # Klassenname des Listeners im neuen sendmail (K5b, aufgenommen dort).
    LISTENER_CLASS_NAME = 'RedmineSendmail::Hooks::MoveHook'
    HOOK = :move_comments_before_source_cleanup

    # Schreibt eine Warnung, wenn sendmail da ist, ohne Listener, und das Quell-Journal Zeilen hat.
    # Ein Fehler hier darf das Verschieben nie abbrechen.
    #
    # @param source_journal [Journal] das Quell-Journal, das gleich aufgeraeumt wird
    # @param new_journal [Journal] das neue Journal im Zielticket
    # @return [Integer, nil] Zahl der betroffenen Zeilen, wenn gewarnt wurde, sonst nil
    def self.warn_if_dispatches_get_lost(source_journal, new_journal)
      return unless defined?(RedmineSendmailDispatch) && !listener_registered? && RedmineSendmailDispatch.table_exists?

      count = RedmineSendmailDispatch.where(journal_id: source_journal.id).count
      return if count.zero?

      RedmineMoveComments.log(
        :warn,
        "#{count} redmine_sendmail dispatch row(s) of journal ##{source_journal.id} are not re-pointed to journal " \
        "##{new_journal.id}: the installed redmine_sendmail has no listener for #{HOOK} (old version) " \
        'and loses the assignment to the comment when the source journal is cleaned up. Update redmine_sendmail'
      )
      count
    rescue StandardError => e
      RedmineMoveComments.log(:warn, "sendmail check failed for journal ##{source_journal&.id}: #{RedmineMoveComments.describe_error(e)}")
      nil
    end

    # @return [Boolean] ob der Listener des neuen sendmail fuer den Hook angemeldet ist
    def self.listener_registered?
      Redmine::Hook.hook_listeners(HOOK).any? { |listener| listener.class.name == LISTENER_CLASS_NAME }
    end
  end
end
