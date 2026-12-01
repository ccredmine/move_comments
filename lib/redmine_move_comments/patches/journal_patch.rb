# frozen_string_literal: true

module RedmineMoveComments
  module Patches
    # Zustand, den der Hook controller_journals_edit_post am Journal hinterlaesst (Vertrag mit den Nachbar-Plugins
    # und dem Kern-Controller; frueher per module_eval zur Laufzeit angelegt):
    #   wrong_new_issue_id  eingegebene Ziel-ID, wenn das Verschieben abgelehnt wurde, sonst nil
    #   moved_to_issue_id   ID des Zieltickets nach erfolgreichem Verschieben mit Einstellung redirect_after_move
    module JournalPatch
      attr_accessor :wrong_new_issue_id, :moved_to_issue_id
    end
  end
end
