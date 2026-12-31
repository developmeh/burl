require "raylib-cr/raygui"
require "raylib-widgets/line_edit"
require "./app"
require "./footer"
require "./app_identity_draw"
require "./app_identity_wide"
require "./app_identity_link"
require "./app_identity_revoke"
require "./app_identity_people"
require "./app_identity_people_draw"
require "./app_person_pair"
require "./app_person_pair_draw"

module Burl
  module UI
    # Turning identity on (plan 411, SLICE ID1-ROOT, note 1105): the two
    # Settings rows and the walkthrough they open, drawn to REVIEW 1097's
    # j1 frames as REVIEW 1163 redrew them. The walkthrough sits in the
    # Serve dialog's place and style, and its steps are: which key (1), put
    # it in ssh-agent (only when the agent does not hold a key burl just
    # made), and the name and scope (last).
    #
    # **Nothing here reads `~/.ssh` until the walkthrough opens.** The rows
    # read identity.json only; `Burl::Identity.local_keys` runs on the way
    # into step 1 and nowhere else (`identity_spec` watches the opens).
    #
    # The private half never passes through burl: a new key is written by
    # ssh-keygen and added by ssh-add, which read it themselves.
    class App
      IDENTITY_TITLE_H  =  26
      IDENTITY_PAD      =  10
      IDENTITY_LINE_H   =  18
      IDENTITY_OPTION_H =  46
      IDENTITY_FIELD_H  =  24
      IDENTITY_BUTTON_H =  28
      IDENTITY_BUTTON_W = 100
      IDENTITY_RADIO_R  =   7

      # `Burl::Attribution.identity` in the app, or a store of its own when
      # the binary set none (a spec building an `App` directly): every
      # read here goes through one, so a row and a write never disagree.
      private def identity_store : Burl::Identity::Store
        Burl::Attribution.identity ||= Burl::Identity::Store.new
      end

      # Every change to identity.json from here. An identity.json this build
      # could not read is moved aside first, never written over, and the
      # footer says where it went (F3).
      #
      # A change that could not be written is said in the footer as a
      # refusal, the way a binding's is ("binding not saved: the file is
      # busy"): another burl held identity.json's lock past
      # `Identity::Store::LOCK_WAIT`, or the file or its directory refused
      # the write (`AtomicReplace.replace` refuses an existing file that is
      # not writable, where a rename used to replace it), or the disk did
      # (a full disk raises a plain IO::Error from the write or the fsync).
      private def identity_update!(&block : Burl::Identity::Config -> _) : Nil
        # Turning identity off or on, or changing its key, ends a pause on
        # the old key's agent (burl-fable item 3).
        clear_sign_refusal!
        begin
          moved = identity_store.update!(&block)
          # Which key is this machine's for the file decides which shaders
          # are "yours" (SHADER-TRUST), so the answer is asked again.
          redecide_shaders!
          return unless moved
        rescue IO::TimeoutError
          return say_refusal!("identity not saved: #{Burl::Identity::FILE} is busy")
        rescue ex : IO::Error
          # File::Error, and the plain IO::Error a full disk raises from
          # the write or the fsync (burl-support2, I2).
          return say_refusal!("identity not saved: #{ex.message}")
        end
        say_status!("#{Burl::Identity::FILE} could not be read; kept as #{tilde(moved)}")
      end

      # The identity.json this build could not read, or nil (F3).
      def identity_unreadable : String?
        identity_store.config.unreadable
      end

      def identity_global : Burl::Identity::Root?
        identity_store.config.global
      end

      def identity_pinned? : Bool
        identity_store.config.pinned?(@db.path)
      end

      # --- the Settings section's words (REVIEW 1686) -------------------

      # Whether a save that has to sign could, for each of the two keys the
      # Settings section names: asked when Settings opens and after the
      # walkthrough returns, not every frame (a silent agent costs
      # `UI_LIST_TIMEOUT`). Nil when there is no such key, where signing is
      # nobody's business. REVIEW 1692: the answer is a red ! beside the
      # control, not text in the section.
      @identity_this_state : Burl::Identity::AgentState? = nil
      @identity_others_state : Burl::Identity::AgentState? = nil

      def refresh_identity_agent! : Nil
        socket = identity_store.agent_socket
        @identity_this_state = identity_signing_root.try { |r| Burl::Identity.signing_state(r, socket) }
        @identity_others_state = identity_global.try { |r| Burl::Identity.signing_state(r, socket) }
      end

      # The key this notebook signs with: its pin, else the default.
      private def identity_signing_root : Burl::Identity::Root?
        identity_store.config.for_file(@db.path)
      end

      # One red !: which key it speaks for, what is wrong with it, and the
      # words its popup says (REVIEW 1692 Q1: each control whose own key
      # cannot sign has its own).
      record IdentityBang, root : Burl::Identity::Root, state : Burl::Identity::AgentState

      # The ! for `which` (:this or :others), or nil when its key can sign.
      def identity_bang(which : Symbol) : IdentityBang?
        root, state = which == :this ? {identity_signing_root, @identity_this_state} : {identity_global, @identity_others_state}
        return nil unless root && state
        state.signs? ? nil : IdentityBang.new(root, state)
      end

      # The command a click on the ! copies, or nil where `ssh-add` is not
      # the fix (a silent agent: Q4, the click opens the walkthrough).
      def identity_bang_command(bang : IdentityBang) : String?
        return nil unless bang.state.no_agent? || bang.state.not_holding?
        return identity_wide_run(bang.root.key_path) if identity_bang_wide?(bang)
        "ssh-add #{tilde(bang.root.key_path)}"
      end

      # The popup, a paragraph per entry, as REVIEW 1692's frames id2-03 and
      # id2-04 say it: what is not allowed and why, the command, then what a
      # click does.
      def identity_bang_lines(bang : IdentityBang) : Array(String)
        return identity_wide_bang_lines(bang) if identity_bang_wide?(bang)
        name = bang.root.name
        key = tilde(bang.root.key_path)
        case bang.state
        when Burl::Identity::AgentState::NoAgent
          ["ssh-agent is not running, so burl is not allowed to save changes as #{name} (#{identity_key_why(bang.root)}).",
           "Start an agent, then run: ssh-add #{key}",
           "Click the ! to copy the command."]
        when Burl::Identity::AgentState::NotHolding
          ["ssh-agent does not hold this key, so burl is not allowed to save changes as #{name}. Run: ssh-add #{key}",
           "Click the ! to copy the command."]
        else
          ["ssh-agent did not answer, so burl is not allowed to save changes as #{name}. Is it waiting for a passphrase?",
           "Click the ! to see the key step."]
        end
      end

      # Why the key file cannot sign by itself, in a clause.
      private def identity_key_why(root : Burl::Identity::Root) : String
        why = Burl::Identity::KeyFile.read(root.key_path).why
        return "its key has a passphrase, so only the agent can sign" if why.nil? || why.includes?("passphrase")
        "burl cannot sign from its key file: #{why}"
      end

      # What a click on a ! does: copy its command, or for a silent agent
      # open the walkthrough on the key step (Q4).
      private def identity_bang_click!(which : Symbol) : Nil
        return unless bang = identity_bang(which)
        if command = identity_bang_command(bang)
          RaylibWidgets::Clipboard.write(command)
          say_status!("copied: #{command}")
        else
          open_identity_panel!(which == :this)
        end
      end

      # Who this notebook signs as, in words: its own key, the default, or
      # nobody.
      def identity_this_line : String
        config = identity_store.config
        if pin = config.pins[Burl::Identity.file_key(@db.path)]?
          "#{pin.name}#{identity_file_note(@identity_this_state)} (key pinned to this notebook only)"
        elsif global = config.global
          "#{global.name}#{identity_file_note(@identity_this_state)} (your default)"
        else
          "nobody: its writes are not signed"
        end
      end

      # REVIEW 1692 Q5: the line that names a key says when the key file, not
      # the agent, is what signs for it.
      private def identity_file_note(state : Burl::Identity::AgentState?) : String
        state.try(&.from_file?) ? " (key file, no passphrase)" : ""
      end

      def identity_others_line : String
        if root = identity_global
          "#{root.name}#{identity_file_note(@identity_others_state)}"
        else
          identity_unreadable ? "unreadable: they are not signed" : "none: they are not signed"
        end
      end

      # Under each key, what signs for it (REVIEW 1692, Q3 A): the key file
      # when it has no passphrase, else ssh-agent, said by where it stands.
      def identity_key_signs_text(local : Burl::Identity::LocalKey) : String
        if @identity_agent_silent
          "ssh-agent did not answer: burl cannot tell whether it holds this key"
        elsif local.in_agent
          "signs through ssh-agent, which holds it"
        elsif local.file_signs
          "signs from the key file: no passphrase, no ssh-agent needed"
        elsif local.file_wide
          identity_wide_said(local.root.key_path)
        elsif @identity_agent_running
          "has a passphrase: needs ssh-agent, which does not hold it"
        else
          "has a passphrase: needs ssh-agent, which is not running"
        end
      end

      # The picked key, when nothing can sign for it yet: the block under
      # the options says so, with the command.
      def identity_pick_problem : Burl::Identity::LocalKey?
        option = identity_options[@identity_choice]?
        return nil unless option && option.kind == :key && (local = option.key)
        return nil if local.in_agent || local.file_signs || @identity_agent_silent
        local
      end

      def identity_pick_problem_text(local : Burl::Identity::LocalKey) : String
        return identity_wide_said(local.root.key_path) if local.file_wide
        name = File.basename(local.root.key_path)
        @identity_agent_running ? "#{name} cannot sign yet: ssh-agent does not hold it." : "#{name} cannot sign yet: ssh-agent is not running."
      end

      private def identity_copy_pick_command! : Nil
        return unless local = identity_pick_problem
        command = identity_pick_command(local)
        RaylibWidgets::Clipboard.write(command)
        say_status!("copied: #{command}")
      end

      # One option of step 1: a key to make, a key that is there, or the
      # way back out once identity is on.
      record IdentityOption, kind : Symbol, label : String, sub : String, key : Burl::Identity::LocalKey? = nil

      @identity_step : String = "key"
      @identity_for_file : Bool = false
      @identity_keys : Burl::Identity::LocalKeys = Burl::Identity::LocalKeys.new([] of Burl::Identity::LocalKey, 0)
      @identity_choice : Int32 = 0
      @identity_pass_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new
      @identity_name_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new
      @identity_scope_file : Bool = false
      @identity_root : Burl::Identity::Root? = nil
      # The passphrase a key made here was given, kept only until it is
      # handed to ssh-add on the agent step, then cleared.
      @identity_made_pass : String = ""
      @identity_made : Bool = false
      @identity_error : String? = nil

      # The Serve dialog's place (j1 frames: "in the Serve dialog's place
      # and style"), read from the one source rather than copied.
      def identity_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        serve_panel_bounds
      end

      private def in_identity_panel?(px : Int32, py : Int32) : Bool
        x, y, w, h = identity_panel_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # ------------------------------------------------ the walkthrough

      # "manage..." on the machines row (ID1-LINK). Reads the file only: no
      # `~/.ssh`, no agent, until Link is pressed. Here rather than beside
      # the rest of linking in `app_identity_link.cr` because the dialog's
      # state is written in this file only (`nix/arch`, "app state is
      # written in one file"); linking moves it through `#identity_show!`
      # and `#identity_say!`.
      def open_machines_panel! : Nil
        close_settings_dropdowns!
        cancel_trust_overlay!
        @settings_menu.close
        @mode = Mode::Identity
        arm_identity_press!
        identity_show!("machines")
        # Opening it is the look at whose trust changed (REVIEW 3080).
        trust_look!
      end

      # The dialog's step, with its error line cleared.
      protected def identity_show!(step : String) : Nil
        @identity_step = step
        @identity_error = nil
      end

      # The dialog's error line: why the last press did nothing, or nil.
      protected def identity_say!(line : String?) : Nil
        @identity_error = line
      end

      # The door: "set up..." or "change..." (`for_file` false) and
      # "pin..." (true). Reads `~/.ssh` and asks the agent which keys it
      # holds, here and only here.
      def open_identity_panel!(for_file : Bool) : Nil
        close_settings_dropdowns!
        @settings_menu.close
        @mode = Mode::Identity
        arm_identity_press!
        @identity_for_file = for_file
        @identity_step = "key"
        @identity_error = nil
        @identity_root = nil
        @identity_made = false
        @identity_made_pass = ""
        @identity_pass_field.set("")
        @identity_scope_file = for_file
        @identity_agent_silent = false
        held = identity_held_keys
        @identity_agent_running = !@identity_agent_silent && Burl::Identity.agent_running?(identity_store.agent_socket)
        @identity_keys = Burl::Identity.local_keys(Burl::Identity.ssh_dir, held, Burl::Attribution.host)
        current = identity_current
        @identity_choice = identity_options.index { |o| o.key.try(&.root.fingerprint) == current.try(&.fingerprint) } || 0
      end

      # What this door changes: the file's pin from "pin...", else the
      # global choice.
      private def identity_current : Burl::Identity::Root?
        config = identity_store.config
        @identity_for_file ? config.pins[Burl::Identity.file_key(@db.path)]? : config.global
      end

      # Step 1's options, in the order j1-walkthrough-key draws them: the
      # new burl key first while there is none, then each Ed25519 key in
      # `~/.ssh`, then the way back out once identity is on.
      def identity_options : Array(IdentityOption)
        options = [] of IdentityOption
        unless @identity_keys.ed25519.any? { |k| File.basename(k.root.key_path) == Burl::Identity::BURL_KEY }
          options << IdentityOption.new(:make, "Make a new key for burl",
            "writes ~/.ssh/#{Burl::Identity::BURL_KEY}, used for nothing else")
        end
        current = identity_current
        @identity_keys.ed25519.each do |local|
          in_use = current.try(&.fingerprint) == local.root.fingerprint
          sub = identity_key_signs_text(local)
          sub += " - in use" if in_use
          options << IdentityOption.new(:key, "#{tilde(local.root.key_path)}   #{short_fingerprint(local.root.fingerprint)}", sub, local)
        end
        options << IdentityOption.new(:import, "Import a key file...", "an Ed25519 SSH key from elsewhere")
        if current
          options << (@identity_for_file ? IdentityOption.new(:off, "Follow the global choice", "this file signs as every other file does") : IdentityOption.new(:off, "Turn identity off", "writes are named by the hostname again, unsigned"))
        end
        options
      end

      private def tilde(path : String) : String
        home = Path.home.to_s
        path.starts_with?("#{home}/") ? "~#{path[home.size..]}" : path
      end

      # `SHA256:Qm9u...7Hk`, as the frames draw it: enough to recognise,
      # short enough for a row.
      def short_fingerprint(fingerprint : String) : String
        AuthorCard.short_fingerprint(fingerprint)
      end

      def identity_choose_next! : Nil
        return unless @identity_step == "key"
        n = identity_options.size
        @identity_choice = (@identity_choice + 1) % n if n > 0
        @identity_error = nil
      end

      def identity_choose_prev! : Nil
        return unless @identity_step == "key"
        n = identity_options.size
        @identity_choice = (@identity_choice - 1) % n if n > 0
        @identity_error = nil
      end

      def identity_toggle_scope! : Nil
        @identity_scope_file = !@identity_scope_file
      end

      # Next on step 1, Add on the agent step, Turn on on the last: the
      # one verb the right-hand button runs, whichever step is showing.
      def identity_next! : Nil
        @identity_error = nil
        case @identity_step
        when "key"      then identity_take_key!
        when "agent"    then identity_add_to_agent!
        when "name"     then identity_turn_on!
        when "machines" then open_link_picker!
        end
      end

      def identity_back! : Nil
        @identity_error = nil
        case @identity_step
        when "agent" then @identity_step = "key"
        when "name"  then @identity_step = @identity_made && !identity_agent_holds?(@identity_root) ? "agent" : "key"
        when "link"  then @identity_step = "machines"
        end
      end

      private def identity_take_key! : Nil
        option = identity_options[@identity_choice]? || return
        case option.kind
        when :off
          identity_update! do |config|
            @identity_for_file ? config.unpin!(@db.path) : (config.global = nil)
          end
          close_identity_panel!
        when :make
          pass = @identity_pass_field.text
          begin
            root = Burl::Identity.make_key!(Burl::Identity.ssh_dir, pass, Burl::Attribution.host,
              "burl@#{Burl::Attribution.host}")
          rescue ex : Burl::Identity::KeygenFailed
            @identity_error = ex.message
            return
          end
          @identity_pass_field.set("")
          @identity_made_pass = pass
          @identity_made = true
          identity_to_root!(root)
          # A key made a moment ago is in no agent yet, unless the agent
          # read ~/.ssh since (GNOME's reads it only when it starts,
          # measured on a throwaway agent): so the agent step, once.
          @identity_step = identity_agent_holds?(root) ? "name" : "agent"
        when :import
          open_file_browser!(BrowsePurpose::IdentityKey, Dir.exists?(Burl::Identity.ssh_dir) ? Burl::Identity.ssh_dir : Path.home.to_s)
        when :key
          local = option.key.not_nil!
          identity_to_root!(local.root)
          # A key that was already there and is not in the agent is
          # allowed: burl does not know its passphrase, so the first save
          # that needs it refuses and says to run ssh-add (Q3).
          @identity_step = "name"
        end
      end

      # The file browser's pick for "Import a key file...": a private key
      # with its `.pub` beside it, or the `.pub` itself. Used where it is
      # (REVIEW 1163 item 8); burl reads only the public half. Returns why
      # it cannot be used, or nil once the walkthrough is on its last step.
      def identity_take_key_file!(path : String) : String?
        pub = path.ends_with?(".pub") ? path : "#{path}.pub"
        unless File.file?(pub)
          return "#{File.basename(path)} has no #{File.basename(pub)} beside it; run ssh-keygen -y -f #{path} > #{pub}"
        end
        root = Burl::Identity::Root.from_pub(pub, Burl::Attribution.host)
        return "#{File.basename(pub)} is not an Ed25519 key: burl signs with Ed25519 only" unless root
        identity_to_root!(root)
        @identity_step = "name"
        @mode = Mode::Identity
        nil
      end

      private def identity_to_root!(root : Burl::Identity::Root) : Nil
        @identity_root = root
        @identity_name_field.set(identity_current.try(&.name) || root.name)
      end

      private def identity_agent_holds?(root : Burl::Identity::Root?) : Bool
        return false unless root
        identity_held_keys.includes?(root.public_key)
      end

      # Whether the last list of the agent's keys went unanswered.
      @identity_agent_silent = false
      # Whether an agent answered the list (or was only slow), for what each key says signs for it.
      @identity_agent_running = false

      # The agent's keys, asked within UI_LIST_TIMEOUT (burl-fable item 2).
      # Once a list has gone unanswered the walkthrough does not ask again
      # until it is opened again, so each step costs no second wait.
      private def identity_held_keys : Array(Bytes)
        return [] of Bytes if @identity_agent_silent
        keys = Burl::Identity.held_keys?(identity_store.agent_socket, Burl::Identity::UI_LIST_TIMEOUT)
        @identity_agent_silent = keys.nil?
        keys || [] of Bytes
      end

      private def identity_add_to_agent! : Nil
        root = @identity_root || return
        if message = Burl::Identity.add_to_agent!(root.key_path, @identity_made_pass, identity_store.agent_socket)
          @identity_error = message.empty? ? "ssh-add could not add #{tilde(root.key_path)}" : message
          return
        end
        @identity_made_pass = ""
        @identity_step = "name"
      end

      private def identity_turn_on! : Nil
        chosen = @identity_root || return
        name = @identity_name_field.text.strip
        name = Burl::Attribution.host if name.empty?
        root = Burl::Identity::Root.new(chosen.fingerprint, chosen.public_key, name, chosen.key_path)
        identity_update! do |config|
          @identity_scope_file ? config.pin!(@db.path, root) : (config.global = root)
        end
        close_identity_panel!
      end

      def identity_unpin! : Nil
        identity_update! { |config| config.unpin!(@db.path) }
        refresh_identity_agent!
      end

      # Every way out of the dialog comes through here: its last step, Escape,
      # a press beside it, and another notebook opened under it. No
      # passphrase is held after it, neither the typed one nor the one of a
      # key just made.
      private def identity_leave! : Nil
        @identity_made_pass = ""
        @identity_pass_field.set("")
      end

      # Escape, or a press beside the dialog, while it is up.
      private def identity_escaped! : Nil
        identity_leave! if @mode == Mode::Identity
      end

      # The dialog as another notebook finds it: closed, on no step of the
      # one before, with no key chosen, no name typed, no scope picked, no
      # add, removal or end of a key begun, and no list kept. A press after
      # the change finishes nothing that was begun in another notebook.
      private def identity_reset! : Nil
        identity_leave!
        @identity_step = "key"
        @identity_for_file = false
        @identity_scope_file = false
        @identity_root = nil
        @identity_made = false
        @identity_error = nil
        @identity_name_field.set("")
        trust_leave!
        cancel_revoke!
        link_drop_lists!
      end

      # Back to the Settings panel the walkthrough was opened from, which
      # now shows the row it changed.
      private def close_identity_panel! : Nil
        identity_leave!
        refresh_identity_agent!
        @mode = Mode::Settings
      end

      # Whether a passphrase is held: one typed into the key step, or the
      # one of a key just made that waits for the agent step. Never the
      # text.
      def identity_passphrase_held? : Bool
        !@identity_made_pass.empty? || !@identity_pass_field.text.empty?
      end

      def identity_focused_field : RaylibWidgets::LineEdit?
        return trust_focused_field if trust_overlay_open?
        case @identity_step
        when "key"
          identity_options[@identity_choice]?.try(&.kind) == :make ? @identity_pass_field : nil
        when "name" then @identity_name_field
        end
      end

      def identity_type_char(ch : Char) : Nil
        return if trust_overlay_open? && trust_type_char(ch)
        identity_focused_field.try &.insert_char(ch)
      end

      private def update_identity : Nil
        update_person_pair!
        return if dispatch_keys(Keys::Chain::IdentityCommit) { |row| fire!(row); true }
        if key_input.mods.accel?
          update_text_field_accel
        else
          dispatch_keys(Keys::Chain::IdentityKeys) { |row| fire!(row); true }
          update_text_field_keys
          while (ch = Raylib.get_char_pressed) > 0
            identity_type_char(ch.chr)
          end
        end
        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        return if trust_add_press!(mx, my)
        if i = @identity_option_rects.index { |r| identity_hit?(r, mx, my) }
          @identity_choice = i
          @identity_error = nil
          return
        end
        if i = @identity_scope_rects.index { |r| identity_hit?(r, mx, my) }
          @identity_scope_file = i == 1
          return
        end
        return if in_identity_panel?(mx, my)
        @actions["escape"].call
      end

      private def identity_hit?(r : Tuple(Int32, Int32, Int32, Int32), px : Int32, py : Int32) : Bool
        px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3]
      end

      # ------------------------------------------------ a save it refused

      # The standing refusal to sign, while it lasts: set from a refused
      # write's own exception, never from a refusal for another reason
      # (another program writing), and ended only by a write that goes
      # through, Ctrl+S, or an identity change (burl-fable item 1).
      @sign_refused : Burl::Identity::SignRefused? = nil
      # Whether others can read the refused key's file, read once when the
      # refusal is noted, so the footer does not look at the file each frame.
      @sign_refused_wide = false

      # The one place a refusal to sign is read, from the exception that
      # carries it (burl-fable item 1: a global mailbox, read twice, lost the
      # pause). True when `cause` was one; any other refusal changes nothing.
      private def note_sign_refusal!(cause : Exception?) : Bool
        return false unless cause.is_a?(Burl::Identity::SignRefused)
        @sign_refused = cause
        @sign_refused_wide = identity_refusal_wide?(cause)
        true
      end

      # A write went through, so the refusal it described is over. Called
      # where the refused-write count resets, so this file stays its writer.
      private def clear_sign_refusal! : Nil
        @sign_refused = nil
      end

      # After an agent that did not answer, the autosave stops asking it
      # until the next Ctrl+S, which signs whatever this says: one freeze
      # per save the person asked for, never a repeating one (F2,
      # burl-coordinator). A write that goes through clears it.
      def identity_agent_silent? : Bool
        @identity_agent_silent
      end

      def sign_paused? : Bool
        @sign_refused.is_a?(Burl::Identity::AgentSilent)
      end

      # Every flush but Ctrl+S's, while paused: refused before the agent
      # is asked, as the silent agent refused, so each caller keeps the
      # text as it does after any refused flush -- the editor stays open
      # with it (the held body), and a quit keeps it in the recovered
      # folder (F2 residual, burl-coordinator). Nothing to write, nothing
      # refused.
      private def refuse_while_sign_paused! : Nil
        refused = @sign_refused
        return unless refused.is_a?(Burl::Identity::AgentSilent)
        return unless @body_autosaver.dirty? || body_differs_from_base?
        again = Burl::Identity::AgentSilent.new(refused.message || "ssh-agent did not answer", refused.deadline, refused.request_budget)
        raise again
      end

      # The footer's line while the autosave is being refused for want of a
      # signature (j1-save-refused mark 1). It lasts as long as the refusal:
      # the next write that goes through clears it, by itself.
      def sign_refusal_text : String?
        @sign_refused.try { |refusal| sign_refusal_line(refusal, @sign_refused_wide) }
      end

      # The save slot's "not saved" (j1-save-refused mark 2), for every
      # refusal to sign, the ones whose reason stays on stderr included.
      def sign_refused? : Bool
        !@sign_refused.nil?
      end

      # What a rule reads (`identity <key> <value>`): the two rows' state
      # always, and the walkthrough's while it is open.
      def manifest_identity(j : JSON::Builder) : Nil
        j.field "identity" do
          j.object do
            j.field "global", identity_global.try(&.name) || "off"
            j.field "file", identity_pinned? ? "pinned" : "follows"
            j.field "unreadable", identity_unreadable ? "yes" : "no"
            j.field "machines_row", manifest_machines_row
            # REVIEW 1686: the section's words, so a rule asserts what a golden
            # only photographs.
            j.field "this_line", identity_this_line
            j.field "others_line", identity_others_line
            # REVIEW 1692: the red ! of each control and what its popup says.
            j.field "bang_this", identity_bang(:this).try { |b| identity_bang_lines(b).join(" | ") } || ""
            j.field "bang_others", identity_bang(:others).try { |b| identity_bang_lines(b).join(" | ") } || ""
            if @mode == Mode::Identity
              j.field "step", @identity_step
              j.field "title", identity_title
              j.field "options", identity_options.map(&.label).join(" | ")
              j.field "notes", identity_options.map(&.sub).join(" | ")
              j.field "pick_problem", identity_pick_problem.try { |l| identity_pick_problem_text(l) } || ""
              j.field "pick_command", identity_pick_problem.try { |l| identity_pick_command(l) } || ""
              j.field "choice", identity_options[@identity_choice]?.try(&.label) || ""
              j.field "go", identity_go_label
              j.field "scope", @identity_scope_file ? "file" : "global"
              j.field "name", @identity_name_field.text
              j.field "passphrase_length", @identity_pass_field.text.size.to_s
              j.field "error", @identity_error || ""
              manifest_link(j) if @identity_step.in?("machines", "link")
            end
          end
        end
      end

      private def identity_actions : Hash(String, Proc(Nil))
        verb_table({
          # The doors, from the two Settings rows and from a script.
          "identity-set-up"           => -> { open_identity_panel!(false) },
          "identity-pin"              => -> { open_identity_panel!(true) },
          "identity-unpin"            => -> { identity_unpin! },
          "identity-copy-key-command" => -> { identity_copy_pick_command!; nil },
          "identity-bang-this"        => -> { identity_bang_click!(:this); nil },
          "identity-bang-others"      => -> { identity_bang_click!(:others); nil },
          # The walkthrough's own verbs, named so a scenario can drive every
          # control a mouse reaches (`tracing_actions`' rule).
          "identity-choose-next" => -> { identity_choose_next! },
          "identity-choose-prev" => -> { identity_choose_prev! },
          "identity-scope"       => -> { identity_toggle_scope! },
          "identity-next"        => -> { identity_next! },
          "identity-back"        => -> { identity_back! },
          # ID1-LINK: the machines row's door and the dialog's Link a machine....
          "identity-machines"  => -> { open_machines_panel! },
          "identity-link-open" => -> { open_link_picker! },
          # F4b: the confirmation over the dialog, and its two buttons.
          "identity-revoke-confirm" => -> { revoke_confirm! },
          "identity-revoke-cancel"  => -> { cancel_revoke! },
          # TRUST-DIALOG: Other people, Copy key, and the boxes over the dialog.
          "identity-copy-key"             => -> { copy_home_key! },
          "identity-trust-add"            => -> { open_trust_add! },
          "identity-trust-paste"          => -> { start_trust_paste! },
          "identity-trust-pair-show"      => -> { trust_pair_show! },
          "identity-trust-pair-type"      => -> { trust_pair_type! },
          "identity-trust-add-confirm"    => -> { trust_add_confirm! },
          "identity-trust-remove-confirm" => -> { trust_remove_confirm!(false) },
          "identity-trust-keep-verified"  => -> { trust_remove_confirm!(true) },
          "identity-trust-cancel"         => -> { cancel_trust_overlay! },
          "identity-trust-level-verified" => -> { trust_pick_level!("verified") },
          "identity-trust-level-trusted"  => -> { trust_pick_level!("trusted") },
          "identity-trust-field"          => -> { trust_toggle_field! },
          # PAIR-PERSON: P2's Close, P3's Pair, P4's Allow.
          "identity-person-close" => -> { person_close! },
          "identity-person-pair"  => -> { person_pair! },
          "identity-person-allow" => -> { person_typer_allow! },
          # The picker's wheel, one row down, for a scenario that scrolls past
          # rows sorted first (burl-support2's L4).
          "identity-link-scroll" => -> { link_scroll_by!(1) },
        })
      end
    end
  end
end
