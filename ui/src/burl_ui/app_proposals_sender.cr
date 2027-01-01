require "raylib-widgets/line_edit"

module Burl
  module UI
    # Naming a sender, trusting it and picking its policy, in the proposal
    # pane (plan 280, SLICE MR-TRUST 2b, note 1067), as Paul approved the
    # frames in REVIEW 2367: Name... and Trust... at the header's right end
    # (proposal-sender-first), and the sender's settings in place of the
    # items (proposal-sender-settings, -trusted). Only a person trusts a
    # sender, one at a time (2367 Q1). The data is `Burl::Senders`.
    @[Part("window")]
    class App
      # Every sender this notebook knows, by token, read with the list.
      @proposal_senders = {} of String => Burl::Senders::Sender
      # Each arrival's sender token, by import id (ID1-SENDER: a machine's key
      # when its signature over the arrival's root holds, else the copy's
      # lineage token), and each key-named sender's own name.
      @proposal_sender_tokens = {} of String => String
      @proposal_key_names = {} of String => String
      # Whether each token names its sender by a machine key (`Senders.key_named?`),
      # asked once per token while the list stands. A copy is always Guarded.
      @proposal_key_named = {} of String => Bool
      # The header's name box while Name... is open.
      @proposal_name_field = RaylibWidgets::LineEdit.new
      @proposal_naming = false
      # The settings being edited, until Save or Cancel: the sender, and
      # its trust, policy and primary mark as they stand on screen.
      @proposal_settings : {String, Bool, String, Bool}? = nil

      # A render fixture: every arrival as if a machine's key had signed it
      # (`proposal-pin-key-sender`). No golden can hold a live signature, as
      # signing needs an ssh-agent per machine, so the frame draws a pinned
      # key and name instead; id1_sender_spec drives the real path.
      PROPOSAL_FIXTURE_KEY = {"SHA256:1YRW+DEeFmPEssUs7rQDDQJ+FmWh0MrbWjEzJwXI8LM", "pauls-mbp"}
      @proposal_pinned_key : {String, String}? = nil
      # `proposal-pin-two-keys`: every second arrival is signed by another
      # key that carries the same name (SENDERNAME, REVIEW 2708).
      PROPOSAL_FIXTURE_KEY_2 = {"SHA256:a2tra2tra2tra2tra2tra2tra2tra2tra2tra2tra2s", "pauls-mbp"}
      @proposal_pinned_two = false

      private def load_proposal_senders! : Nil
        @proposal_senders = Burl::Senders.all(@db.db).to_h { |s| {s.token, s} }
        @proposal_key_named = {} of String => Bool
        if pinned = @proposal_pinned_key
          second = @proposal_pinned_two ? PROPOSAL_FIXTURE_KEY_2 : pinned
          @proposal_sender_tokens = @proposals.map_with_index { |e, i| {e.import_id, i.odd? ? second[0] : pinned[0]} }.to_h
          @proposal_key_names = {pinned[0] => pinned[1], second[0] => second[1]}
          return
        end
        @proposal_sender_tokens = @proposals.compact_map { |e| Burl::Senders.token_for(@db.db, e.import_id).try { |t| {e.import_id, t} } }.to_h
        @proposal_key_names = @proposal_sender_tokens.values.uniq!.compact_map { |t| Burl::Senders.key_name(@db.db, t).try { |n| {t, Burl::Identity::Link.display_name(n)} } }.to_h
      end

      # `proposal-pin-key-sender`: the pane reads every arrival as signed
      # by `PROPOSAL_FIXTURE_KEY`'s machine (ID1-SENDER's frames, REVIEW
      # 2383). `proposal-pin-held-policy`: see `pin_held_policy!`. True
      # when `step` was either.
      private def run_proposal_pin_step(step : String) : Bool
        case step
        when "proposal-pin-key-sender"
          @proposal_pinned_key = PROPOSAL_FIXTURE_KEY
        when "proposal-pin-two-keys"
          @proposal_pinned_key = PROPOSAL_FIXTURE_KEY
          @proposal_pinned_two = true
        when "proposal-pin-key-row"
          # The pinned key as a sender this file has recorded, as a real
          # arrival under it leaves one, so Name... has a row to name.
          Burl::WriteTransaction.open(@db.db) { |conn| Burl::Senders.record!(conn, PROPOSAL_FIXTURE_KEY[0]) }
        when "proposal-pin-held-policy"
          pin_held_policy!
        else
          return false
        end
        refresh_proposals!
        refresh_proposal_footer!
        true
      end

      # The pinned key's sender as the footer says it: the name a person
      # gave it, else its own with the mark; nil with no pin.
      def proposal_pinned_label : String?
        @proposal_pinned_key.try { |(token, name)| Burl::Senders.alias_of(@db.db, token) || Burl::Senders.unchecked(name) }
      end

      # `proposal-pin-held-policy`: each listed arrival's sender row holds
      # trust and Sender wins, as a file saved before a copy could only be
      # Guarded holds it (REVIEW 2566's after-update frame). Nothing can set
      # that for a copy now, so the fixture writes the row itself.
      private def pin_held_policy! : Nil
        @proposal_sender_tokens.values.uniq!.each do |token|
          @db.db.exec "UPDATE senders SET trusted = 1, policy = 'sender_wins' WHERE token = ?", token
        end
      end

      def proposal_sender_record(entry : Burl::Proposals::Entry) : Burl::Senders::Sender?
        proposal_sender_token(entry).try { |t| @proposal_senders[t]? }
      end

      # "my laptop", or "copy 73d8" for a sender nobody has named.
      def proposal_sender(entry : Burl::Proposals::Entry) : String
        proposal_sender_record(entry).try(&.alias_name) || proposal_key_name(entry) ||
          entry.copy_id.try { |id| "copy #{id[0, 4]}" } || "a copy"
      end

      # The sender as the title and the settings header name it: a key's own
      # name carries the mark until a person names the sender (REVIEW 2708).
      # The list row shows `#proposal_sender`, the name alone.
      def proposal_sender_title(entry : Burl::Proposals::Entry) : String
        return proposal_sender(entry) if proposal_sender_record(entry).try(&.alias_name)
        proposal_key_name(entry).try { |name| Burl::Senders.unchecked(name) } || proposal_sender(entry) # rule:sendermark
      end

      # The line under the settings header: a key's words, whether a person
      # named the sender, and how many of its arrivals are listed; for a
      # copy, its id once it has a name.
      def proposal_settings_sub(entry : Burl::Proposals::Entry) : String
        token = proposal_sender_token(entry) || return ""
        named = !@proposal_senders[token]?.try(&.alias_name).nil?
        parts = [] of String
        if proposal_key_named?(token)
          arrivals = @proposal_sender_tokens.count { |_, t| t == token }
          parts << "its words: #{link_words(token)}" << (named ? "named by you" : "not named") # rule:senderwords
        else
          arrivals = Burl::Drains.arrivals_of_copy(@db.db, token)
          parts << (named ? "copy #{token[0, 4]}" : "not named")
        end
        parts << "#{arrivals} #{arrivals == 1 ? "arrival" : "arrivals"}"
        parts.join(" · ")
      end

      PROPOSAL_TRUST_SETTLES = "Its policy can then settle contested items when its copies arrive."
      PROPOSAL_TRUST_CHECK   = "Check its words on that computer's screen before you trust it."
      PROPOSAL_TRUST_NO_COPY = "Only a sender named by a machine's key can be trusted."

      # The gray lines under Trust this sender.
      def proposal_trust_notes(token : String) : Array(String)
        proposal_key_named?(token) ? [PROPOSAL_TRUST_SETTLES, PROPOSAL_TRUST_CHECK] : [PROPOSAL_TRUST_NO_COPY]
      end

      # The header's tag: "trusted · policy: sender wins" for a trusted
      # sender (REVIEW 1045's trusted-policy frame), "new sender · not
      # trusted" on a sender's first arrival (2367's proposal-sender-first),
      # and "not trusted" otherwise. A copy whose row still holds trust
      # reads "not trusted · policy: guarded", what applies (REVIEW 2566).
      def proposal_trust_tag(entry : Burl::Proposals::Entry) : String
        sender = proposal_sender_record(entry)
        if sender && sender.trusted
          return "not trusted · policy: guarded" unless proposal_key_named?(sender.token)
          return "trusted · policy: #{sender.policy.tr("_", " ")}"
        end
        first = proposal_sender_token(entry).try { |t| proposal_first_arrival?(t) }
        first ? "new sender · not trusted" : "not trusted"
      end

      # Whether `token` names its sender by a machine key. Only such a
      # sender may be trusted or hold a deciding policy (REVIEW 2559 item 4).
      def proposal_key_named?(token : String) : Bool
        @proposal_key_named.put_if_absent(token) { Burl::Senders.key_named?(@db.db, token) }
      end

      # The deciding policy a copy's row still holds from before a copy
      # could only be Guarded, as the settings name it, or nil.
      def proposal_stale_policy(token : String) : String?
        return nil if proposal_key_named?(token)
        held = @proposal_senders[token]?.try(&.policy) || return nil
        PROPOSAL_POLICIES.find { |(value, _, _, _)| value == held && value != "guarded" }.try(&.[1])
      end

      def proposal_sender_token(entry : Burl::Proposals::Entry) : String?
        @proposal_sender_tokens[entry.import_id]?
      end

      # The name a key-named sender's machine gave itself, or nil.
      def proposal_key_name(entry : Burl::Proposals::Entry) : String?
        proposal_sender_token(entry).try { |t| @proposal_key_names[t]? }
      end

      # Whether `token` has sent exactly one arrival: every listed arrival
      # under it, a key-named sender's copies counted together.
      private def proposal_first_arrival?(token : String) : Bool
        return Burl::Drains.arrivals_of_copy(@db.db, token) == 1 unless token.starts_with?("SHA256:")
        @proposal_sender_tokens.count { |_, t| t == token } == 1
      end

      def proposal_trusted?(entry : Burl::Proposals::Entry) : Bool
        sender = proposal_sender_record(entry) || return false
        sender.trusted && proposal_key_named?(sender.token)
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
        return unless proposal_sender_token(entry)
        @proposal_settings = nil
        @proposal_name_field.set(proposal_sender_record(entry).try(&.alias_name) || "", select_all: true)
        @proposal_naming = true
      end

      def proposal_name_cancel! : Nil
        @proposal_naming = false
      end

      # Enter: the name is saved, or cleared when the box is blank.
      def proposal_name_save! : Nil
        token = selected_proposal.try { |e| proposal_sender_token(e) } || return proposal_name_cancel!
        name = @proposal_name_field.text
        @proposal_naming = false
        proposal_act! { Burl::WriteTransaction.open(@db.db) { |conn| Burl::Senders.name!(conn, token, name) } }
      end

      # Trust...: the sender's settings take the place of the items.
      def proposal_settings_open! : Nil
        entry = selected_proposal || return
        token = proposal_sender_token(entry) || return
        sender = @proposal_senders[token]?
        @proposal_naming = false
        # A copy opens as what applies to it: not trusted, guarded (REVIEW 2566).
        sender = nil unless proposal_key_named?(token)
        @proposal_settings = {token, sender.try(&.trusted) || false, sender.try(&.policy) || "guarded",
                              sender.try(&.primary) || false}
      end

      def proposal_settings_cancel! : Nil
        @proposal_settings = nil
      end

      # Ticking Trust this sender off puts the policy back to guarded and
      # drops the primary mark, which only a trusted sender may hold. A copy
      # cannot be trusted, so the box does nothing for one.
      def proposal_settings_trust_toggle! : Nil
        token, trusted, policy, primary = @proposal_settings || return
        return unless trusted || proposal_key_named?(token)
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
