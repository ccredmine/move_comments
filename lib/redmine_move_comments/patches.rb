# frozen_string_literal: true

module RedmineMoveComments
  # Haengt die Patches per prepend an die Kernklassen (Code-Standard Abschnitt 3).
  # init.rb laeuft bereits innerhalb von to_prepare (plugin_loader.rb:60-62); die Methode ist idempotent
  # und darf bei jedem erneuten Laden von init.rb (Code-Reload) wieder aufgerufen werden.
  # Journal bekommt nur neue Accessoren, es wird keine Methode eines Fremdplugins ueberschrieben
  # (keine Alias-Kette, Abschnitt 3.3).
  module Patches
    def self.apply
      prepend_once(Journal, JournalPatch)
    end

    def self.prepend_once(target, patch)
      target.prepend(patch) unless target.ancestors.include?(patch)
    end
  end
end
