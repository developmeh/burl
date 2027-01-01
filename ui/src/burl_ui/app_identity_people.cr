require "openssl"
require "digest/sha256"
require "burl-backend/burl/identity_trust"
require "burl-backend/burl/identity_trust_seen"
require "burl-backend/burl/identity_device_signer"
require "./app"
require "./write_reason"
require "./person_pairing"
require "./trusted_shaders"

module Burl
  module UI
    # Other people in Settings > Identity (plan 411, REVIEW 2187, slice
    # TRUST-DIALOG; frames trust-t1-identity-people, trust-t2-add-key,
    # trust-t3-remove-confirm and trust-p1-add-person, as Paul approved
    # them). This file holds the state and the verbs; the drawing is
    # `app_identity_people_draw.cr`.
    #
    # Every verb writes one signed trust record (`Identity::Trust.record!`)
    # with this machine's key, through ssh-agent, as Link and Revoke do. A
    # refused signature writes nothing and says why where the frames put
    # it. Who is trusted is read from the file, never kept.
    @[Part("identity")]
    class App
      # The people read last, and what they were read from: this file's
      # root and the trust records. Either changing reads them again.
      @people_cache : Tuple(Tuple(String, String, String), Array(Burl::Identity::Trust::Person))? = nil
      @alias_ticks_cache : Tuple(Tuple(String, String, String), Set(String))? = nil

      # T2: open, its two fields, which one takes keys, the level picked.
      @trust_add_open : Bool = false
      @trust_paste_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new
      @trust_name_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new
      @trust_name_typed : Bool = false
      @trust_focus_name : Bool = false
      @trust_level : String = "verified"
      # P1 (only while `PersonPairing.on?`): the chooser over the dialog.
      @trust_choose_open : Bool = false
      # T3: the person the confirmation is about, by fingerprint.
      @trust_remove_target : String? = nil

      def trust_overlay_open? : Bool
        @trust_add_open || @trust_choose_open || !@trust_remove_target.nil? || person_open?
      end

      # The notebook is in the key: two notebooks can hold the same rows by count.
      private def people_key(home : String) : Tuple(String, String, String)
        {home, @db.notebook_id, Burl::Identity::TrustSeen.stamp(@db.db)}
      end

      # Every person this file trusts at verified or trusted, as this
      # machine reads it (`Trust.people`), by name.
      def trust_people : Array(Burl::Identity::Trust::Person)
        home = link_home || return [] of Burl::Identity::Trust::Person
        key = people_key(home.fingerprint)
        if (cached = @people_cache) && cached[0] == key
          return cached[1]
        end
        people = Burl::Identity::Trust.people(@db.db, home.fingerprint)
        @people_cache = {key, people}
        people
      rescue SQLite3::Exception
        [] of Burl::Identity::Trust::Person
      end

      # The aliases whose guidance counts here (T1 mark 2): ticked at the
      # alias level `guidance`.
      def alias_ticked?(fingerprint : String) : Bool
        home = link_home || return false
        key = people_key(home.fingerprint)
        unless (cached = @alias_ticks_cache) && cached[0] == key
          ticked = link_aliases.map(&.fingerprint).select do |alias_fp|
            Burl::Identity::Trust.level_of(@db.db, alias_fp, home.fingerprint) == "guidance"
          end
          @alias_ticks_cache = cached = {key, ticked.to_set}
        end
        cached[1].includes?(fingerprint)
      rescue SQLite3::Exception
        false
      end

      private def trust_forget! : Nil
        trust_drop_lists!
        # A person raised or lowered changes whose shaders draw, at once
        # (SHADER-TRUST).
        redecide_shaders!
      end

      # The two lists dropped and nothing more, as `#link_drop_lists!` is.
      private def trust_drop_lists! : Nil
        @people_cache = nil
        @alias_ticks_cache = nil
      end

      TRUST_BUSY = "Not saved: the file is busy. Press it again."

      # Whether the open notebook holds `fingerprint` at `level` now, the
      # level the pressed row showed. Read at the press, so a row that is
      # no longer what the notebook says writes nothing: the lists are read
      # again and the dialog draws what is there.
      private def trust_shown_still?(fingerprint : String, level : String) : Bool
        home = link_home || return false
        return true if Burl::Identity::Trust.level_of(@db.db, fingerprint, home.fingerprint) == level
        trust_read_again!
        false
      rescue SQLite3::Exception
        identity_say!(TRUST_BUSY)
        false
      end

      private def trust_read_again! : Nil
        identity_say!(nil)
        link_drop_lists!
        trust_drop_lists!
      end

      # The dialog's people half as a notebook leaves it: no chooser, add
      # dialog or confirmation up, nothing pasted or typed, no level
      # picked, and no list kept.
      protected def trust_leave! : Nil
        person_drop! if person_open?
        @trust_add_open = false
        @trust_choose_open = false
        @trust_remove_target = nil
        identity_say!(nil)
        @trust_paste_field.set("")
        @trust_name_field.set("")
        @trust_name_typed = false
        @trust_focus_name = false
        @trust_level = "verified"
        trust_drop_lists!
      end

      # ------------------------------------------------ the verbs

      # T1 mark 1: this machine's key, as one line, for someone who wants to
      # add you.
      def copy_home_key! : Nil
        home = link_home || return
        line = Burl::Identity::Trust.key_line(home.public_key, home.name)
        RaylibWidgets::Clipboard.write(line)
        say_status!("copied this machine's key")
      end

      # T1 mark 2: tick or untick an agent's box, signed with this machine's
      # key. The box shows what the file says, so a refused sign leaves it.
      def toggle_alias_guidance!(fingerprint : String) : Nil
        home = link_home || return
        on = alias_ticked?(fingerprint)
        held = Burl::Identity::Alias.list(@db.db, home.fingerprint).any? { |entry| entry.fingerprint == fingerprint }
        now = held && Burl::Identity::Trust.level_of(@db.db, fingerprint, home.fingerprint) == "guidance"
        return trust_read_again! unless held && now == on
        trust_sign!(fingerprint, on ? "none" : "guidance")
      rescue SQLite3::Exception
        identity_say!(TRUST_BUSY)
      end

      # Trust... on a verified row: raised with no second dialog, since the
      # words were compared when the key was added (T1 mark 5).
      def trust_raise!(fingerprint : String) : Nil
        trust_sign!(fingerprint, "trusted") if trust_shown_still?(fingerprint, "verified")
      end

      # One record, signed, and the people read again. A refusal says why
      # where the dialog says its errors, and writes nothing.
      private def trust_sign!(subject : String, level : String, key : Bytes? = nil, name : String? = nil) : Bool
        identity_say!(nil)
        home = link_home || return false
        Burl::WriteTransaction.with_busy_timeout(0) do
          Burl::Identity::Trust.record!(@db.db, identity_store.signer(home), subject, level, key, name)
        end
        trust_saw_one!(subject)
        trust_forget!
        true
      rescue ex : Burl::Identity::SignRefused
        identity_say!(sign_refusal_line(ex) || ex.message)
        false
      rescue ex : Burl::Identity::Trust::Refused
        identity_say!(trust_sentence(ex.message.to_s))
        false
      rescue ex : ArgumentError
        identity_say!(trust_sentence(ex.message.to_s))
        false
      rescue ex : SQLite3::Exception
        identity_say!(Burl::UI.identity_write_words(Burl::UI.write_reason(ex), TRUST_BUSY))
        false
      end

      # A refusal's words as the frames print them: a sentence.
      private def trust_sentence(text : String) : String
        text.empty? ? text : text[0].upcase + text[1..]
      end

      # "Add a person's key..." (T1 mark 6): the paste dialog, or the P1
      # chooser while pairing is on.
      def open_trust_add! : Nil
        identity_say!(nil)
        if PersonPairing.on?
          @trust_choose_open = true
        else
          start_trust_paste!
        end
      end

      # P1's "Paste a key...", and the direct door while pairing is off.
      def start_trust_paste! : Nil
        identity_say!(nil)
        @trust_choose_open = false
        @trust_add_open = true
        @trust_paste_field.set("")
        @trust_name_field.set("")
        @trust_name_typed = false
        @trust_focus_name = false
        @trust_level = "verified"
      end

      # P1 closes when Show a code or Type their code opens P2 or P3
      # (`app_person_pair.cr`).
      private def close_trust_choose! : Nil
        @trust_choose_open = false
      end

      def cancel_trust_overlay! : Nil
        person_close! if person_open?
        @trust_add_open = false
        @trust_choose_open = false
        @trust_remove_target = nil
        identity_say!(nil)
      end

      # Escape over any of the three: closes it and leaves the dialog.
      def identity_trust_escape! : Bool
        return false unless @mode == Mode::Identity && trust_overlay_open?
        cancel_trust_overlay!
        true
      end

      # The pasted line as a key, or the sentence saying why it is not one
      # (T2 mark 5): not a key, this machine's, ended, or linked.
      def trust_paste_reading : {Bytes, String, String}?
        key, comment = Burl::Identity::Trust.parse_key_line(@trust_paste_field.text)
        {key, comment, Burl::Identity.fingerprint(key)}
      rescue Burl::Identity::Trust::Refused
        nil
      end

      def trust_paste_problem : String?
        text = @trust_paste_field.text.strip
        return nil if text.empty?
        reading = trust_paste_reading || return trust_sentence(Burl::Identity::Trust::NOT_A_KEY)
        home = link_home || return nil
        Burl::Identity::Trust.check!(@db.db, home, reading[2], @trust_level, reading[0])
        nil
      rescue ex : Burl::Identity::Trust::Refused
        trust_sentence(ex.message.to_s)
      rescue ArgumentError | SQLite3::Exception
        nil
      end

      # The name the row will carry: what was typed, else the key line's
      # comment, which the field shows until someone types (T2 mark 2).
      def trust_add_name : String
        typed = @trust_name_field.text.strip
        return typed if @trust_name_typed && !typed.empty?
        trust_paste_reading.try(&.[1]).presence || ""
      end

      def trust_add_ready? : Bool
        !trust_paste_reading.nil? && trust_paste_problem.nil?
      end

      def trust_pick_level!(level : String) : Nil
        @trust_level = level
      end

      def trust_toggle_field! : Nil
        @trust_focus_name = !@trust_focus_name
      end

      # Add (T2 mark 4): one record, then the dialog closes and the row is in
      # Other people. Greyed, it does nothing.
      def trust_add_confirm! : Nil
        return unless @trust_add_open && trust_add_ready?
        reading = trust_paste_reading || return
        name = trust_add_name.presence
        @trust_add_open = false if trust_sign!(reading[2], @trust_level, reading[0], name)
      end

      # Remove... on a trusted row opens T3 for that person.
      def open_trust_remove!(fingerprint : String) : Nil
        identity_say!(nil)
        @trust_remove_target = fingerprint
      end

      def trust_remove_person : Burl::Identity::Trust::Person?
        target = @trust_remove_target || return nil
        trust_people.find { |p| p.fingerprint == target }
      end

      # T3's Remove (`none`) and Keep as verified (`verified`). A refusal
      # keeps the confirmation open with the line saying why.
      def trust_remove_confirm!(keep_verified : Bool) : Nil
        person = trust_remove_person
        unless person
          @trust_remove_target = nil
          identity_say!(LINK_LIST_CHANGED)
          return
        end
        if keep_verified && !trust_shown_still?(person.fingerprint, "trusted")
          @trust_remove_target = nil
          return
        end
        @trust_remove_target = nil if trust_sign!(person.fingerprint, keep_verified ? "verified" : "none")
      end

      # The person T3 was about is gone (a drain landed under it): close it.
      def forget_trust_remove! : Nil
        @trust_remove_target = nil
      end

      # A press inside T2 on a field or a level, for `#update_identity`:
      # true when it took the press. The rectangles are the last frame's
      # (`app_identity_people_draw.cr`).
      def trust_add_press!(mx : Int32, my : Int32) : Bool
        return person_press!(mx, my) if person_open?
        return false unless @trust_add_open
        if i = @trust_field_rects.index { |r| identity_hit?(r, mx, my) }
          @trust_focus_name = i == 1
          return true
        end
        if rects = @trust_level_rects
          return (trust_pick_level!("trusted"); true) if identity_hit?(rects[0], mx, my)
          return (trust_pick_level!("verified"); true) if identity_hit?(rects[1], mx, my)
        end
        false
      end

      # The field that takes keys while T2 is open, for
      # `#identity_focused_field`.
      def trust_focused_field : RaylibWidgets::LineEdit?
        return person_focused_field if person_open?
        return nil unless @trust_add_open
        @trust_focus_name ? @trust_name_field : @trust_paste_field
      end

      # Typing into Name means it no longer follows the key's comment.
      def trust_type_char(ch : Char) : Bool
        return person_type_char(ch) if person_open?
        field = trust_focused_field || return false
        if @trust_focus_name && !@trust_name_typed
          @trust_name_field.set(trust_add_name)
          @trust_name_typed = true
        end
        field.insert_char(ch)
        true
      end

      # ------------------------------------------------ for a script

      # A person's key made from their name, so a frame's fingerprints and
      # words never move between runs. The private half is used only to
      # stand in a scenario, never kept.
      def self.scenario_person_key(name : String) : OpenSSL::PKey::Ed25519
        OpenSSL::PKey::Ed25519.from_raw_private_key(Digest::SHA256.digest("burl render person #{name}"))
      end

      # The TRUST-DIALOG script steps, true when `step` was one:
      # `trust-person:<name>:<level>` records the named person's key at that
      # level, signed by this machine; `trust-paste:<name>` opens T2 with that
      # person's key line pasted; `trust-remove:<n>` presses Remove... on the nth person;
      # `alias-guidance:<n>` ticks the nth alias's box; `link-with:<name>`
      # links a machine minted from that name, both halves; `trust-by:` and
      # `agent-by:` are such a machine's records (`#script_trust_by!`,
      # `#script_agent_by!`); `trust-seen` keeps the levels that stand as last
      # seen in Identity (`#script_trust_seen!`).
      def run_trust_step(step : String) : Bool
        name, _, arg = step.partition(':')
        case name
        when "trust-person"
          person, _, level = arg.partition(':')
          key = App.scenario_person_key(person).raw_public_key
          trust_sign!(Burl::Identity.fingerprint(key), level, key, person) || raise "trust-person: #{@identity_error}"
        when "trust-paste"
          open_trust_add!
          start_trust_paste!
          @trust_paste_field.set(Burl::Identity::Trust.key_line(App.scenario_person_key(arg).raw_public_key, arg))
        when "trust-remove"
          person = trust_people.select { |p| p.level == "trusted" }[arg.to_i]?
          person ? open_trust_remove!(person.fingerprint) : identity_say!(LINK_LIST_CHANGED)
        when "alias-guidance"
          entry = link_aliases[arg.to_i]?
          entry ? toggle_alias_guidance!(entry.fingerprint) : identity_say!(LINK_LIST_CHANGED)
        when "link-with"
          script_link_with!(arg)
        when "trust-by"
          script_trust_by!(arg)
        when "trust-seen"
          script_trust_seen!
        when "agent-by"
          script_agent_by!(arg)
        when "person-pin"
          run_person_pin(arg)
        when "person-copy-code"
          person_copy_code!
        else
          return false
        end
        true
      end

      private def script_link_with!(name : String) : Nil
        home = link_home || raise "link-with: identity is off for this file"
        signer = script_machine(name)
        other = signer.root
        Burl::WriteTransaction.open(@db.db) { |tx| Burl::Identity.record_root!(tx, other) }
        Burl::Identity::Link.sign_half!(@db.db, identity_store.signer(home), other.fingerprint)
        Burl::Identity::Link.sign_half!(@db.db, signer, home.fingerprint)
        link_forget!
      end

      # A machine minted from its name, as `link-with:` links it, signing
      # with its own key.
      private def script_machine(name : String) : Burl::Identity::DeviceSigner
        key = App.scenario_person_key(name)
        public_key = key.raw_public_key
        root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "")
        Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
      end

      # `trust-by:<machine>:<person>:<level>`: that machine's record for the
      # named person's key, in the open file, as its own burl would write it.
      private def script_trust_by!(spec : String) : Nil
        machine, person, level = (spec.split(':') + [""] * 3).first(3)
        key = App.scenario_person_key(person).raw_public_key
        Burl::Identity::Trust.record!(@db.db, script_machine(machine), Burl::Identity.fingerprint(key), level, key, person)
        trust_forget!
      end

      # `agent-by:<machine>:<agent>`: an agent's key minted from its name,
      # certified by that machine under the name, with the machine's tick
      # that its guidance counts.
      private def script_agent_by!(spec : String) : Nil
        machine, _, agent = spec.partition(':')
        signer = script_machine(machine)
        public_key = App.scenario_person_key("agent #{agent}").raw_public_key
        fingerprint = Burl::Identity.fingerprint(public_key)
        certificate = signer.sign(Burl::Identity::Alias.statement(signer.root.fingerprint, public_key, agent))
        Burl::WriteTransaction.open(@db.db) do |tx|
          tx.exec("INSERT OR IGNORE INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
            fingerprint, public_key, agent)
          tx.exec(<<-SQL, fingerprint, signer.root.fingerprint, agent, certificate)
            INSERT OR IGNORE INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
            VALUES (?, ?, ?, ?)
            SQL
        end
        Burl::Identity::Trust.record!(@db.db, signer, fingerprint, "guidance")
        trust_forget!
      end

      # What a rule reads while the dialog is open (as `#manifest_link`,
      # from what the last frame read, never a query).
      private def manifest_people(j : JSON::Builder) : Nil
        people = @people_cache.try(&.[1]) || [] of Burl::Identity::Trust::Person
        j.field "people", people.map { |p| "#{p.name}:#{p.level}" }.join(" | ")
        j.field "alias_ticks", (@alias_ticks_cache.try(&.[1]) || Set(String).new).size.to_s
        j.field "trust_overlay", @trust_add_open ? "add" : @trust_choose_open ? "choose" : @trust_remove_target ? "remove" : ""
        j.field "trust_level", @trust_level
        j.field "pairing", PersonPairing.on?.to_s
        j.field "shader_words", TrustedShaders.on?.to_s
        manifest_person(j)
      end
    end
  end
end
