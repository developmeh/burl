require "raylib-widgets/line_edit"

module Burl
  module UI
    # Naming a sender, trusting it and picking its policy, in the proposal
    # pane (plan 280, SLICE MR-TRUST 2b, note 1067), as Paul approved the
    # frames in REVIEW 2367: Name... and Trust... at the header's right end
    # (proposal-sender-first), and the sender's settings in place of the
    # items (proposal-sender-settings, -trusted). Only a person trusts a
    # sender, one at a time (2367 Q1). The data is `Burl::Senders`.
    class App
      # Every sender this notebook knows, by token, read with the list.
      @proposal_senders = {} of String => Burl::Senders::Sender
      # The header's name box while Name... is open.
      @proposal_name_field = RaylibWidgets::LineEdit.new
      @proposal_naming = false
      # The settings being edited, until Save or Cancel: the sender, and
      # its trust, policy and primary mark as they stand on screen.
      @proposal_settings : {String, Bool, String, Bool}? = nil

      private def load_proposal_senders! : Nil
        @proposal_senders = Burl::Senders.all(@db.db).to_h { |s| {s.token, s} }
      end

      def proposal_sender_record(entry : Burl::Proposals::Entry) : Burl::Senders::Sender?
        entry.copy_id.try { |id| @proposal_senders[id]? }
      end

      # "my laptop", or "copy 73d8" for a sender nobody has named.
      def proposal_sender(entry : Burl::Proposals::Entry) : String
        proposal_sender_record(entry).try(&.alias_name) || entry.copy_id.try { |id| "copy #{id[0, 4]}" } || "a copy"
      end

      # The header's tag: "trusted · policy: sender wins" for a trusted
      # sender (REVIEW 1045's trusted-policy frame), "new sender · not
      # trusted" on a sender's first arrival (2367's proposal-sender-first),
      # and "not trusted" otherwise.
      def proposal_trust_tag(entry : Burl::Proposals::Entry) : String
        sender = proposal_sender_record(entry)
        if sender && sender.trusted
          return "trusted · policy: #{sender.policy.tr("_", " ")}"
        end
        first = entry.copy_id.try { |id| Burl::Drains.arrivals_of_copy(@db.db, id) == 1 }
        first ? "new sender · not trusted" : "not trusted"
      end

      def proposal_trusted?(entry : Burl::Proposals::Entry) : Bool
        proposal_sender_record(entry).try(&.trusted) || false
      end

      def proposal_naming? : Bool
        @proposal_naming
      end

      def proposal_name_field : RaylibWidgets::LineEdit
        @proposal_name_field
      end

      def proposal_settings : {String, Bool, String, Bool}?
        @proposal_settings
      end

      # Name...: the title becomes a text box holding the current name.
      def proposal_name_start! : Nil
        entry = selected_proposal || return
        return unless entry.copy_id
        @proposal_settings = nil
        @proposal_name_field.set(proposal_sender_record(entry).try(&.alias_name) || "", select_all: true)
        @proposal_naming = true
      end

      def proposal_name_cancel! : Nil
        @proposal_naming = false
      end

      # Enter: the name is saved, or cleared when the box is blank.
      def proposal_name_save! : Nil
        token = selected_proposal.try(&.copy_id) || return proposal_name_cancel!
        name = @proposal_name_field.text
        @proposal_naming = false
        proposal_act! { Burl::WriteTransaction.open(@db.db) { |conn| Burl::Senders.name!(conn, token, name) } }
      end

      # Trust...: the sender's settings take the place of the items.
      def proposal_settings_open! : Nil
        entry = selected_proposal || return
        token = entry.copy_id || return
        sender = @proposal_senders[token]?
        @proposal_naming = false
        @proposal_settings = {token, sender.try(&.trusted) || false, sender.try(&.policy) || "guarded",
                              sender.try(&.primary) || false}
      end

      def proposal_settings_cancel! : Nil
        @proposal_settings = nil
      end

      # Ticking Trust this sender off puts the policy back to guarded and
      # drops the primary mark, which only a trusted sender may hold.
      def proposal_settings_trust_toggle! : Nil
        token, trusted, policy, primary = @proposal_settings || return
        @proposal_settings = trusted ? {token, false, "guarded", false} : {token, true, policy, primary}
      end

      def proposal_settings_policy!(policy : String) : Nil
        token, trusted, _, primary = @proposal_settings || return
        return unless policy == "guarded" || trusted
        @proposal_settings = {token, trusted, policy, primary}
      end

      def proposal_settings_primary_toggle! : Nil
        token, trusted, policy, primary = @proposal_settings || return
        return unless trusted
        @proposal_settings = {token, trusted, policy, !primary}
      end

      # Save: from the next arrival on. Items already waiting stay waiting.
      def proposal_settings_save! : Nil
        token, trusted, policy, primary = @proposal_settings || return
        @proposal_settings = nil
        proposal_act! do
          Burl::WriteTransaction.open(@db.db) do |conn|
            if trusted
              Burl::Senders.trust!(conn, token)
              Burl::Senders.set_policy!(conn, token, policy)
              primary ? Burl::Senders.mark_primary!(conn, token) : Burl::Senders.unmark_primary!(conn, token)
            else
              Burl::Senders.untrust!(conn, token)
            end
          end
        end
      end

      # Escape in the pane steps out of the name box, then out of the
      # settings, before it closes the pane. True when it did either.
      def proposal_escape! : Bool
        return false unless @mode == Mode::Proposals
        if @proposal_naming
          @proposal_naming = false
          return true
        end
        return false unless @proposal_settings
        @proposal_settings = nil
        true
      end

      # A character typed into the name box after Name...; nothing otherwise.
      def proposal_type_char(ch : Char) : Nil
        @proposal_name_field.insert_char(ch) if @proposal_naming
      end

      # Enter saves the name box; it does nothing else in the pane.
      def proposal_enter! : Nil
        proposal_name_save! if @proposal_naming
      end

      # Selecting another proposal leaves the name box and the settings.
      private def forget_proposal_sender_edits! : Nil
        @proposal_naming = false
        @proposal_settings = nil
      end

      private def proposal_sender_actions : Hash(String, Proc(Nil))
        {
          "proposal-enter"                 => -> { proposal_enter!; nil },
          "proposal-name"                  => -> { proposal_name_start!; nil },
          "proposal-name-save"             => -> { proposal_name_save!; nil },
          "proposal-name-cancel"           => -> { proposal_name_cancel!; nil },
          "proposal-trust"                 => -> { proposal_settings_open!; nil },
          "proposal-settings-trust"        => -> { proposal_settings_trust_toggle!; nil },
          "proposal-settings-sender-wins"  => -> { proposal_settings_policy!("sender_wins"); nil },
          "proposal-settings-home-wins"    => -> { proposal_settings_policy!("home_wins"); nil },
          "proposal-settings-primary"      => -> { proposal_settings_policy!("primary"); nil },
          "proposal-settings-guarded"      => -> { proposal_settings_policy!("guarded"); nil },
          "proposal-settings-mark-primary" => -> { proposal_settings_primary_toggle!; nil },
          "proposal-settings-save"         => -> { proposal_settings_save!; nil },
          "proposal-settings-cancel"       => -> { proposal_settings_cancel!; nil },
        } of String => Proc(Nil)
      end
    end
  end
end
