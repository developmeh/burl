require "raylib-cr/raygui"
require "./app"
require "./footer"
require "./app_send"
require "./app_sync"
require "./app_sync_pins"
require "./app_pair"
require "./app_serve_click"
# The deliberate reversal of ADR-0034 §6, done the way that section's own
# comment asked for: "a clear require, not something buried" (#394).
#
# `backend/src/burl.cr` -- the file `ui/`'s shard depends on and the file
# `serve.cr`'s own header names as the boundary -- still does not
# require `./serve` or `./totp`, and `serve_spec.cr`'s "does not require
# the serve tree" example is unchanged. What is new is this second,
# independent require, reaching `Burl::Serve::Host` the same way
# `backend/src/burl/cli.cr` always has: directly, and by name, rather
# than through `burl.cr`. `packages.burl-ui` now links a listening
# socket, and this line is where that stops being implicit -- see
# ADR-0034 §6's 2026-09-06 amendment for what that costs and what still
# bounds it (nothing here constructs a `Burl::Serve::Host` except
# `#start_serving!`, which nothing calls except the "Serve" action a
# person clicks).
require "burl-backend/burl/serve"

module Burl
  module UI
    # The "Serve" panel (#394, epic #323 phase 1): the UI half of a
    # backend that has existed since ADR-0034 with no door into it from
    # `burl-ui` at all. Reopens `App` on `app_help.cr`'s pattern -- a
    # fixed centred panel, mostly text, Escape and click-away both leave
    # it -- with two raygui controls added for the two decisions a
    # person actually has to make here: whether to reach the LAN, and
    # when to stop.
    #
    # ## What this file does not do
    #
    # It does not checkpoint the database before serving. That looks
    # like an omission next to ADR-0034's own framing of #323 ("serve a
    # drained file or refuse") and it is not one: ADR-0034 §1 corrects
    # that framing on the backend's own account -- `Burl::Serve::Host`
    # answers `GET /burl` with `Database#publish_snapshot_to`, a
    # `VACUUM INTO` from a read transaction that sees committed WAL
    # content with **no checkpoint required**, per request, for as long
    # as the server runs. `Burl::Database::CheckpointBusy` is `#save`'s
    # exception, and this file never calls `#save`. Serving is complete
    # by construction on every fetch; there is nothing for this panel to
    # do about it, and adding a checkpoint call here would be solving a
    # problem the backend does not have while doing nothing about the one
    # it does.
    #
    # It does not build mDNS/discovery, phase 2's reintegration UI, or a
    # phone client -- all explicitly out of scope for #394, per #323's
    # own comment thread and ADR-0034 §8.
    class App
      SERVE_PANEL_MAX_W = 440
      # 600 since the list of burls on this network sits under the pull
      # fields (plan 411, D1a Revision 1 and frame 08 Revision 2, approved
      # by Paul 2026-10-16 and 2026-10-17). 380 held the serve half and the
      # pull fields; three rows of the list add 5 + 30 + 3 x 45 + 12. A
      # window too short for 600 gets the
      # band's scroll (plan 285), and `#serve_panel_bounds` still clamps
      # to `content_h`, so the panel never overhangs the footer (#265).
      SERVE_PANEL_MAX_H  = 600
      SERVE_PANEL_MARGIN =  16
      SERVE_PANEL_PAD    =  10
      SERVE_TITLE_H      =  26
      SERVE_LINE_H       =  20
      SERVE_CONTROL_H    =  22
      SERVE_BUTTON_H     =  28

      private def serve_border_color : Raylib::Color
        Chrome.border
      end

      SERVE_ERROR = Raylib::RED
      # How many lines `Footer.wrap` may spend on either of this panel's
      # two instruction sentences (#436) -- `app_conflicts.cr`'s
      # `CONFLICT_REFUSAL_MAX_LINES` and `app_file_menu.cr`'s
      # `HINT_MAX_LINES` own precedent for "capped, not unbounded", sized
      # to what the two actual sentences need at `SERVE_PANEL_MAX_W`
      # (one line each) with a line of slack for a narrower window rather
      # than for a longer sentence -- `Footer.wrap` truncates the folded
      # remainder rather than growing past the cap, so a cap that turns
      # out too small loses a tail instead of overflowing the panel.
      SERVE_TEXT_MAX_LINES = 2
      # The stopped panel's first sentence with `@serve_carries` after it
      # (#420, #433). Three lines is what the longest counts plan 285
      # drew (1,248 conflicts, 37 shortcuts) took at both 1000x700 and
      # 500x300, sheets 6-7.
      SERVE_INTRO_MAX_LINES = 3
      # Same red the CLI's own "this is reachable from the network" line
      # earns nowhere -- the terminal has no colour there, and this panel
      # can afford one for the one sentence in it that is a warning
      # rather than a status.
      SERVE_WARNING = Raylib::RED

      # The receive box and the running line under it while it is ticked
      # (FIX B4, plan 1507, REVIEW 1628, Paul: B). "Other devices", because a
      # phone paired with this host sends changes back with no code.
      # `#send_refusal_text` quotes the label to the person on the far end.
      SERVE_RECEIVE_LABEL   = "Let other devices send changes back"
      SERVE_RECEIVE_RUNNING = "other devices can send changes back into this database"

      # The code's half of the running panel (REVIEW 2939).
      SERVE_SHOW_W     = 130
      SERVE_HIDE_W     = 100
      SERVE_NO_CODE    = "No code showing."
      SERVE_WHO_NEEDS  = "New phones, computers and browsers need one."
      SERVE_ASKED_HINT = "Show a code only if you know who that is."
      SERVE_READ_ALOUD = "Read this code aloud, or hand it to the other machine."
      SERVE_CHANGES    = "It changes every 30 seconds."

      # What the code's half drew this frame, for the manifest.
      @serve_code_drawn : String? = nil
      @serve_asked_drawn : String? = nil
      @serve_code_button : String? = nil
      # A request a scenario pins: the harness cannot make one over the
      # network.
      @serve_asked_pinned : Burl::Serve::Host::CodeAsk? = nil

      def pin_serve_asked! : Nil
        @serve_asked_pinned = Burl::Serve::Host::CodeAsk.new("192.168.1.77", Time.local(2026, 12, 23, 14, 31, 0))
      end

      def show_serve_code! : Nil
        @serve_host.try(&.gate.show!)
      end

      def hide_serve_code! : Nil
        @serve_host.try(&.gate.hide!)
      end

      # The live server, or `nil` for "not serving". Declared here with
      # its default, on `@browse_purpose`'s own precedent (Crystal
      # accepts a declaration-with-default from any file reopening the
      # class) -- it belongs beside the panel that shows it.
      #
      # **Deliberately not reset by the `"serve"` action that opens the
      # panel, and not reset by `"escape"` either.** A `Burl::Serve::Host`
      # is a live socket, not panel state: closing the panel must not
      # silently drop a connection a person on another machine may be
      # mid-fetch through (`Mode::Serve`'s own comment). The only writers
      # are `#start_serving!`, `#stop_serving!`, and the four places that
      # must not outlive the `@database` a running host reads
      # (`#open_database!`, `#new_database!` and `#shutdown!` in `app.cr`,
      # and the `"new-empty-database"` action).
      @serve_host : Burl::Serve::Host? = nil

      # `Serve::Host#handled` when last looked at.
      @serve_handled_seen = 0_i64

      # Once a pass: a request the host answered since the last pass may
      # have changed what the Serve panel or the footer shows, and came in
      # with no key pressed (plan 1509 IDLECPU).
      private def notice_serve_requests! : Nil
        handled = @serve_host.try(&.handled) || return
        return if handled == @serve_handled_seen
        @serve_handled_seen = handled
        async_changed!
      end

      # The "Allow connections from other devices on this network"
      # checkbox's own state -- read only by `#start_serving!`, at the
      # moment a server is actually constructed, which is what makes it
      # an *intent* rather than a live fact about the address a running
      # host is bound to. `#draw_serve_panel` reads the running host's
      # own `@address` for the truth once one exists; this field only
      # matters again the next time `#start_serving!` runs.
      #
      # Off by default, on ADR-0034 §6's own rule restated for this
      # surface: reaching the LAN is a second, explicit decision, never
      # the default a person gets by pressing the one button that starts
      # serving at all.
      @serve_lan : Bool = false

      # Whether a device holding the code may **send a `.burl` back**
      # and have it drained into this database (#448's receive route).
      #
      # Its own checkbox rather than a second meaning for the LAN one,
      # and off by default, on exactly the rule that gave LAN its own
      # tick: ADR-0034 SS6 says reaching further is always a second
      # explicit decision, never something a person gets by pressing the
      # one button that starts serving. LAN widens who can *read*; this
      # widens what they can *do*, which is the larger of the two --
      # `Serve::Host` gates the route on `@receive_enabled` for the same
      # reason and defaults it false.
      #
      # The app could not set it at all before this: `#start_serving!`
      # built the `Host` with no `receive_enabled:`, so the only way to
      # a receiving server was `burl-backend serve --receive=true` from
      # a terminal, and serving from the app answered "receiving is
      # disabled on this host" to every upload.
      @serve_receive : Bool = false

      # What `#start_serving!` says when binding failed -- a port already
      # taken by something else, most plausibly. Cleared when the panel
      # is (re)opened, on `@browse_error`'s own "cleared on the way in"
      # rule, so a session that closes the panel and reopens it does not
      # keep showing a refusal from an attempt two minutes ago.
      @serve_error : String? = nil

      # What a fetch would carry beyond the notes (#420, #433), as the
      # stopped panel's second sentence, or `nil` when there is nothing
      # to say. Counted when the panel opens, as the Save As hint counts
      # once when its browser opens: the panel draws every frame, and two
      # COUNTs a frame to say something that changes only when a merge or
      # an import lands is not worth it. Counted again at Stop, because
      # serving with receive on is how conflicts arrive while the panel
      # is open, and Stop is when the stopped half -- the one that says
      # it -- comes back. Decorate's frozen panel counts on freezing.
      @serve_carries : String? = nil

      def count_serve_carries! : Nil
        conflicts, shortcuts = Burl::Serve.carry_counts(@db)
        @serve_carries = Burl::Serve.carries("The copy", conflicts, shortcuts)
      end

      # The stopped panel's first sentence, and what a fetch would carry
      # after it. One source for the draw and the manifest's
      # `serve_intro`, on `#browse_hint`'s reason: a rule can only say
      # the sentence on screen is the whole sentence if both read it here.
      def serve_intro : String
        intro = "Starts a server other machines on this network can fetch a copy of this database from."
        (carried = @serve_carries) ? "#{intro} #{carried}." : intro
      end

      # --- the middle scrolls (plan 285, the 500x300 frame) ------------
      #
      # At 500x300 the panel has 248px and its contents need about 320,
      # and with Start and Pull pinned to the bottom the fields ran under
      # them. Paul approved Settings' answer for the same size: the title
      # and the buttons stay put, and everything between them is clipped
      # to one band and scrolls.
      #
      # In pixels rather than in `Overlay::Scroll`'s rows, because this
      # panel is a flow of wrapped sentences, checkboxes and fields of
      # three heights, not a grid of equal rows. The struct is still the
      # one that answers `#thumb`, with `row_h` 1.
      #
      # `@serve_scroll` is the *wanted* offset and `@serve_scroll_total`
      # is how tall the contents were last frame -- measured by drawing
      # them, since how many lines the sentence and an error wrap to is
      # only known there. A frame therefore clamps against the previous
      # frame's height, which is what `Overlay::Scroll.fit` does with a
      # resized window: the offset is fixed before the first pixel is
      # drawn, and a stale one is clamped rather than trusted.
      @serve_scroll : Int32 = 0
      @serve_scroll_total : Int32 = 0
      # Set by opening, Tab and Stop, read by the next draw: bring the
      # focused field into the band, so the keyboard never types into a
      # field nobody can see. Only the draw knows where the field is.
      #
      # Stop asks because it recounts what a copy carries. Conflicts that
      # arrive while serving grow the stopped half's sentence by a line,
      # which at 500x300 pushes the address field below the band (plan 285
      # backlog, serve-small-window-stop-carries).
      @serve_reveal_focus : Bool = false
      # Which field had the keyboard, and what it held, when the band last
      # drew. When it changes between two draws, the draw reveals the field
      # as Tab does; otherwise text typed after the wheel scrolled the field
      # away goes in unseen (plan 285 backlog). It is compared at the draw
      # because a character, a deletion, a caret key and a paste reach the
      # field by four routes, and the field is where all four arrive. `nil`
      # until the panel's first frame, so opening is not read as an edit.
      @serve_field_seen : Tuple(String, String, Int32, Int32)? = nil
      SERVE_SCROLLBAR_W = 6

      # The band between the title rule and the buttons, as `{top, h}`.
      def serve_scroll_band : Tuple(Int32, Int32)
        _, y, _, h = serve_panel_bounds
        top = y + SERVE_TITLE_H + 1
        {top, (y + h - SERVE_PANEL_PAD - SERVE_BUTTON_H - SERVE_PANEL_PAD // 2) - top}
      end

      def serve_scroll : Overlay::Scroll
        _, band_h = serve_scroll_band
        visible = {band_h, @serve_scroll_total}.min
        Overlay::Scroll.new(@serve_scroll.clamp(0, {@serve_scroll_total - visible, 0}.max),
          visible, @serve_scroll_total, 1)
      end

      # Opening the panel starts it at the top, and then shows the field
      # with the keyboard: with three conflicts the sentence wraps to
      # three lines and the address field opens below the band at
      # 500x300 (burl-ff's break pass), and a person would type into a
      # field they cannot see. The first frame measures and reveals it.
      def reset_serve_scroll! : Nil
        @serve_scroll = 0
        @serve_scroll_total = 0
        @serve_reveal_focus = true
        @serve_field_seen = nil
      end

      # Clamped against the measured height once there is one. Before
      # the panel's first frame there is not -- a script's steps run
      # before frame 1 -- so the want is kept and the draw clamps it.
      def scroll_serve!(px : Int32) : Nil
        want = {@serve_scroll + px, 0}.max
        want = {want, serve_scroll.max_offset}.min if @serve_scroll_total > 0
        @serve_scroll = want
      end

      # A row to reveal in place of the focused field, set by another part
      # of the panel (PAIRCHECK's "Unlock and allow", app_pair.cr), read
      # once by `#reveal_serve_field!`. Its own ivar, so the panel's state is
      # written here and nowhere else (burl-seams).
      @serve_reveal_row_y : Int32? = nil

      def reveal_serve_row!(y : Int32) : Nil
        @serve_reveal_row_y = y
        @serve_reveal_focus = true
      end

      def reveal_serve_focus! : Nil
        @serve_reveal_focus = true
      end

      # Tab between the address and the code, and bring the one it lands
      # on into the band.
      def pull_focus_next! : Nil
        @pull_focus = @pull_focus == "url" ? "code" : "url"
        reveal_serve_focus!
      end

      # Give the code field the keyboard and bring it into the band, with
      # the address above it: what a click on a row of the list does once
      # the address is filled (`#reveal_serve_field!`).
      def pull_focus_code! : Nil
        @pull_focus = "code"
        @serve_reveal_address = true
        reveal_serve_focus!
      end

      # Give the field clicked, "url" or "code", the keyboard, and bring it
      # into the band as Tab does (`app_serve_click.cr`).
      def pull_focus_clicked!(field : String) : Nil
        @pull_focus = field
        reveal_serve_focus!
      end

      # Neither the address nor the code has the keyboard: Pair's word field
      # does, while it asks for one of home's words (`app_pair_check.cr`).
      def pull_focus_word! : Nil
        @pull_focus = "word"
      end

      # Set by a row click and read once by the next reveal.
      @serve_reveal_address : Bool = false

      # A typed character, into whichever field has the keyboard: the
      # keyboard's path from `#update_serve` and a script's `type:`, one
      # method, so a scenario types through the path a person does.
      # Nothing goes in while a fetch or a send is running,
      # `#update_serve`'s own gate.
      def serve_type_char(ch : Char) : Nil
        return if transfer_running?
        focused_field.try(&.insert_char(ch))
      end

      # Whether the pointer is over the band, which is the whole of "a
      # click on a part scrolled out of sight does nothing": every hidden
      # part is outside the band, so a control hit-tested only while the
      # pointer is inside it cannot be reached through its hidden part.
      private def serve_pointer_in_band? : Bool
        serve_in_band?(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      private def serve_in_band?(px : Int32, py : Int32) : Bool
        x, _, w, _ = serve_panel_bounds
        top, band_h = serve_scroll_band
        px >= x && px < x + w && py >= top && py < top + band_h
      end

      def serve_intro_lines : Array(String)
        _, _, w, _ = serve_panel_bounds
        Footer.wrap(serve_intro, w - 2 * SERVE_PANEL_PAD, SERVE_INTRO_MAX_LINES) { |s|
          measure_text(s, MENU_FONT_SIZE)
        }
      end

      # Every pixel this panel is responsible for, on the help panel's
      # own "one source rather than a second guess" argument -- read by
      # the draw, the click-away test, and `#modal_overlay_bounds`.
      def serve_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {SERVE_PANEL_MAX_W, @window_w - 2 * SERVE_PANEL_MARGIN}.min
        h = {SERVE_PANEL_MAX_H, content_h - 2 * SERVE_PANEL_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      private def in_serve_panel?(px : Int32, py : Int32) : Bool
        x, y, w, h = serve_panel_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Toggles the LAN checkbox -- the keyboard/script equivalent of
      # clicking it, on `"font-increase"`'s own reason for existing
      # beside a control a mouse can already reach.
      #
      # A no-op while serving, on the same "read but not editable" rule
      # `#draw_serve_panel` draws that state with: changing the bind
      # address takes a stop and a fresh start, and a checkbox that
      # silently changed while it was describing a socket already open
      # would be lying about which address that socket is actually
      # listening on.
      def toggle_serve_lan! : Nil
        return if @serve_host
        @serve_lan = !@serve_lan
      end

      # `#toggle_serve_lan!`'s twin, and a no-op while serving for its
      # reason restated: a socket is already accepting or refusing
      # uploads, and a checkbox that changed under it would be
      # describing a decision the running process never took.
      def toggle_serve_receive! : Nil
        return if @serve_host
        @serve_receive = !@serve_receive
      end

      # Starts `Burl::Serve::Host` against this session's own `@db`, the
      # one construction site ADR-0034 §6's amendment names as the whole
      # of the gate: nothing else in this binary calls
      # `Burl::Serve::Host.new`, and nothing calls this method except the
      # panel's own "Start" control and a script's `"serve-start"` step.
      #
      # ## The sequence, and why it is the CLI's own
      #
      # `backend/src/burl/cli.cr`'s `serve` verb is the one working
      # reference for this: load the persistent host key (`HostKey.load`,
      # which is what makes the fingerprint the same across sessions --
      # a fresh unsaved key every time would make every returning
      # client's pin fail), mint a fresh `Gate` (a new TOTP secret per
      # serve *session*, ADR-0034 §7 -- pairing again is starting again),
      # construct the `Host` against it, and bind. Nothing here invents a
      # second sequence.
      #
      # ## The one thing this method does not do, restated
      #
      # No checkpoint, no drain, nothing that calls `#save`. See this
      # file's own header for why that is ADR-0034 §1's decision and not
      # a gap in this one.
      #
      # A bind failure -- most plausibly `DEFAULT_PORT` already taken by
      # another `burl-backend serve` or a second `burl-ui` window on this
      # machine -- is caught and shown in the panel rather than raised:
      # the broad rescue is `#open_recent!`'s own shape, reporting the
      # exception's class and message rather than swallowing either.
      def start_serving! : Nil
        return if @serve_host
        # Show a code's own host holds the port: Serve takes it over.
        person_close! if person_listening?
        @serve_error = nil
        begin
          host_key = Burl::Serve::HostKey.load
          # Pressing Start also shows the first code (REVIEW 2939).
          gate = Burl::Serve::Gate.new(on_demand: true)
          Burl::Serve::CodeShowTrace.watch(gate)
          host = serve_host_for(gate, host_key)
          bind = @serve_lan ? "0.0.0.0" : Burl::Serve::Host::DEFAULT_BIND
          host.bind(bind, Burl::Serve::Host::DEFAULT_PORT)
          gate.show!
          spawn { host.listen }
          @serve_host = host
          keep_stored_statement(host, host_key.pair)
        rescue ex
          @serve_error = "could not start: #{ex.class}: #{ex.message}"
        end
      end

      # Home's root's statement that this machine serves with its host key
      # (plan 2622, HK2), when one is stored and verifies: read only, so
      # starting Serve asks nobody to sign. One is signed at the first Accept
      # (`Host#accept_pair!`), where the person at home is asked anyway.
      private def keep_stored_statement(host : Burl::Serve::Host, pair : Burl::Serve::HostKeyPair) : Nil
        me = link_home || return
        sent = Burl::Serve::HostStatement.stored(me, pair) || return
        host.host_statement = Burl::Serve::HostStatement::Held.new(me.fingerprint, sent)
      end

      # The host `#start_serving!` runs, built apart so a spec can build
      # the same one without binding `DEFAULT_PORT`. Pairing and signed
      # requests (plan 411, SLICE ID1-PAIR): this file's root, read again
      # per request, and home's Stop list.
      #
      # `forks_enabled` (plan 1507, FIX F3, desk test 1639): a phone adds a
      # notebook by listing titles (`/titles`) and pulling a fork of one
      # note (`/fork`). Both were refused here, so a phone could add a
      # notebook only from `burl-backend serve --forks`. It is on whenever
      # the panel serves, with no box of its own, because neither route
      # admits anyone the gate does not: a caller holding the code or a
      # linked key can already fetch the whole file at `/burl`, so the
      # titles show it nothing new. What a fork leaves at home is a fork
      # record, pinned until that phone's next pull retires it
      # (`burl-backend forks` lists them).
      def serve_host_for(gate : Burl::Serve::Gate, host_key : Burl::Serve::HostKey) : Burl::Serve::Host
        Burl::Serve::Host.new(@db, gate, host_key: host_key,
          receive_enabled: @serve_receive,
          forks_enabled: true,
          home_root: -> { link_home },
          stopped: ->(fingerprint : String) { serve_stopped_list.stopped?(fingerprint, stop_notebook) },
          fork_exe: fork_exe)
      end

      # The `burl-backend` that builds a served fork in a child process
      # (plan 1507, BUG syncfreeze): a fork build is seconds with no yield
      # in it, and built here it held one frame for 17.3 s. `BURL_BACKEND`
      # when it is set, and then only that: one that is not executable (say
      # `none`) is nil, so a run can ask for the build in this process.
      # Otherwise one beside this executable, then PATH. None found is nil,
      # and the host builds in this process as before.
      def fork_exe : String?
        if named = ENV["BURL_BACKEND"]?.presence
          return File.executable?(named) ? named : nil
        end
        beside = Process.executable_path.try { |exe| File.join(File.dirname(exe), "burl-backend") }
        return beside if beside && File.executable?(beside)
        Process.find_executable("burl-backend")
      end

      # Stops the server -- the panel's "Stop" button, a script's
      # `"serve-stop"` step, and the four places that must close it before
      # the `@database` a running host reads stops being this session's
      # own (`#open_database!`, `#new_database!` and `#shutdown!` in
      # `app.cr`, and the `"new-empty-database"` action). Idempotent,
      # since every caller calls it unconditionally rather than checking
      # first.
      def stop_serving! : Nil
        # And Show a code's own host, which reads the same notebook.
        person_close! if person_listening?
        return unless host = @serve_host
        host.close
        @serve_host = nil
        sign_key_forget!
      end

      private def update_serve : Nil
        return if dispatch_keys(Keys::Chain::ServeCommit) { |row| fire!(row); true }
        update_pair!

        # The fetch fibre's handoff, first: a frame that arrives after
        # the transfer finished should open the preview on this frame
        # rather than the next, and once it has, `Mode::Serve` is gone
        # and nothing below should still be reading this panel's input.
        # Only here, unlike Send's handoff (`App#update`): this one opens
        # the merge preview, which must not open over another mode. A fetch
        # that ends with the panel closed waits, holding Send greyed, until
        # Serve is opened again.
        return if pull_handoff?

        # The address and code fields have the keyboard whenever the
        # panel is open and no transfer runs. Tab moves between them; the
        # rest is `app_text_field.cr`'s router, on every other
        # field-bearing mode's shape.
        # Editable in every stage but a transfer, for
        # `#draw_pull_section`'s reason: a person holding an error about
        # an address must be able to change the address. Only a fetch or
        # a send in flight locks the fields, and only because its values
        # are already captured.
        unless transfer_running?
          if key_input.mods.accel?
            # Ctrl+A/C/X/V, and **Ctrl+V is the point** (Paul: "I want to
            # be able to paste in the code"). An address and a six-digit
            # code are exactly what is on a clipboard when somebody
            # reaches this panel, because the other machine is showing
            # both.
            #
            # This is a second handler, not a longer version of the one
            # below: `#update_text_field_keys` is caret motion and
            # deletion, `#update_text_field_accel` is the chords, and
            # every other field-bearing mode calls both. Wiring only the
            # first is why the paste did nothing -- found by pressing
            # Ctrl+V on a real display and watching the field not
            # change, which is the only way to find it.
            update_text_field_accel
          else
            dispatch_keys(Keys::Chain::ServeKeys) { |row| fire!(row); true }
            update_text_field_keys
            while (ch = Raylib.get_char_pressed) > 0
              serve_type_char(ch.chr)
            end
          end
          leave_link_pull_if_typed!
          # **An edit invalidates the check.** `related`'s answer -- how
          # many roots are shared, which base a merge would use, which
          # host was pinned -- belongs to the address that was checked.
          # Leaving it on screen beside a field somebody has since
          # retyped would be the panel describing a host it is no longer
          # pointed at, which is the same species of lie as a button
          # whose label does not match its state. Another notebook opened
          # since retires it too: the answer was about the one checked.
          if @pull_stage == "related" &&
             (@pull_url_field.text != @pull_checked_url ||
             @pull_code_field.text != @pull_checked_code ||
             @db.path != @pull_checked_db)
            @pull_stage = "ask"
            @pull_base = nil
            @pull_shared = 0
            @pull_destination = nil
          end
          retire_send_check_if_edited!
        end

        # The pointer says what a click would do, before the click --
        # `#update_body_link_cursor`'s own reason one pane over. A code
        # and an address that respond to a click but look like prose are
        # a feature nobody finds, which is #441's shape: Paul was told
        # the calendar existed and could not find it.
        Raylib.set_mouse_cursor(
          (serve_hot?(@serve_url_rect) || serve_hot?(@serve_code_rect) ? Raylib::MouseCursor::PointingHand : Raylib::MouseCursor::Default).value)

        # A line of text a notch, Settings' "one row per notch" for the
        # same reason: the overflow is a few lines, not a list.
        wheel = Raylib.get_mouse_wheel_move
        if wheel != 0 && in_serve_panel?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          scroll_serve!(-wheel.sign.to_i * SERVE_LINE_H)
        end

        # **On the release edge, not the press.** burl's clicks fire on
        # release everywhere else and a hit test that reads `pressed?`
        # eats them silently -- which is written down and has bitten this
        # codebase before. Asked before the click-away block below, which
        # reads `pressed?` and would otherwise never see these because
        # `#in_serve_panel?` returns early on them anyway.
        if Raylib::MouseButton::Left.released?
          return if disc_click?
          return if serve_field_click_at?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          if serve_hot?(@serve_code_rect)
            @actions["serve-copy-code"].call
            return
          end
          if serve_hot?(@serve_url_rect)
            @actions["serve-open-url"].call
            return
          end
        end

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # A press inside the panel belongs to whichever raygui control is
        # under it, which hit-tests itself later this same frame in
        # `#draw` -- `#update_settings`'s own reason for the identical
        # early return.
        return if in_serve_panel?(mx, my)
        @actions["escape"].call
      end

      # `code 123456 (18s)`, read fresh every frame rather than cached:
      # `Gate#code`/`#seconds_remaining` are cheap HMAC-SHA1 arithmetic
      # over the wall clock (`Totp.now`), not a value anything has to
      # remember between frames, and a cached copy would be the one way
      # to draw a code that has already rotated.
      #
      # **Under `BURL_UI_CLOCK`, a placeholder** (Paul, 2026-11-20, plan
      # 279 S3, #449): the render harness pins the clock, but a code is
      # also its serve session's random secret, so no pin of the time
      # alone could hold this line still. The harness draws
      # `SERVE_CODE_PLACEHOLDER` instead, the line's own shape with the
      # digits and the countdown fixed, and the real secret, code and
      # countdown are never touched or overridden: `Gate` mints and checks
      # them as always, and what a click copies (`@serve_code_target`) is
      # still the real code. Only the drawn text is pinned, as the
      # footer's saved time is. With the variable unset, as in every real
      # run, the real code is drawn.
      private def serve_code_line(gate : Burl::Serve::Gate) : String
        return SERVE_CODE_PLACEHOLDER if CLOCK_OVERRIDE # rule:servecodepin
        "code #{gate.code}  (#{gate.seconds_remaining}s)"
      end

      # The placeholder's parts, which the footer's serving line draws too.
      SERVE_PLACEHOLDER_DIGITS  = "######"
      SERVE_PLACEHOLDER_SECONDS = 18
      SERVE_CODE_PLACEHOLDER    = "code #{SERVE_PLACEHOLDER_DIGITS}  (#{SERVE_PLACEHOLDER_SECONDS}s)"

      # The two clickable lines in the running panel, recomputed every
      # frame by `#draw_serve_running` and read by `#update_serve` on the
      # next one.
      #
      # Measured from the drawn string rather than from a layout guess,
      # on the manifest's own rule: `#serve_hit_rect` asks
      # `measure_text` the same question `draw_text` will, so the target
      # cannot disagree with the ink about where it is. The code's text
      # changes every second (`(18s)`) and the address changes when the
      # LAN checkbox moves the bind, so neither can be cached.
      #
      # Nil while the panel is not running, which is also the answer
      # while it is not open at all -- so a stale rect cannot make a
      # click land on a line that is no longer drawn.
      @serve_url_rect : Tuple(Int32, Int32, Int32, Int32)? = nil
      @serve_code_rect : Tuple(Int32, Int32, Int32, Int32)? = nil
      # What the click acts on, kept beside the rect that triggers it:
      # the URL without its "serving " prefix, and the code without its
      # countdown. Drawing and acting on the same value is what stops
      # "copy the code" from one day copying `code 123456  (18s)`.
      @serve_url_target : String? = nil
      @serve_code_target : String? = nil
      # The `this machine's words` line as this frame drew it, for the
      # manifest (REVIEW 2558 item 5); nil while the panel is stopped and
      # with identity off.
      @serve_words_drawn : String? = nil

      # The bounding box of one drawn line, with a little vertical slack
      # so a target the height of a glyph is not a target the width of a
      # hair.
      private def serve_hit_rect(x : Int32, y : Int32, text : String) : Tuple(Int32, Int32, Int32, Int32)
        {x, y - 2, measure_text(text, MENU_FONT_SIZE), MENU_FONT_SIZE + 4}
      end

      private def serve_hot?(rect : Tuple(Int32, Int32, Int32, Int32)?) : Bool
        return false unless r = rect
        return false unless serve_pointer_in_band?
        px, py = Raylib.get_mouse_x, Raylib.get_mouse_y
        px >= r[0] && px < r[0] + r[2] && py >= r[1] && py < r[1] + r[3]
      end

      # Copy the code, and say so.
      #
      # `Raylib.set_clipboard_text` takes the `String` directly -- the
      # binding is `LibC::Char*` and Crystal converts. (The *read* side
      # is the broken one: `get_clipboard_text` is declared `Char*`,
      # which is Crystal's 4-byte `Char`, and needs `.as(UInt8*)`. This
      # does not need it, and the note is here so the next person does
      # not copy the wrong neighbour.)
      def copy_serve_code! : Nil
        return unless code = @serve_code_target
        Raylib.set_clipboard_text(code)
        serve_notice!("code copied")
      end

      # Open the address in whatever the desktop uses.
      #
      # `Platform.open_url`, which already exists and already refuses
      # anything that is not an allowed scheme -- not a new seam. #94 is
      # the Platform seam ticket and this is not it.
      def open_serve_url! : Nil
        return unless url = @serve_url_target
        # "opening", not "opened", and the difference is what burl
        # actually knows. `Platform.open_url` reports whether the
        # *spawn* succeeded -- `launch` starts `xdg-open` and does not
        # wait to see whether a browser ever appeared. Under a bare Xvfb
        # with no browser installed it returns true and nothing opens,
        # which is exactly the case this wording is honest about:
        # burl handed the address to the desktop, and what the desktop
        # did with it is not burl's to claim.
        serve_notice!(Platform.open_url(url) ? "opening #{url}" : "could not open #{url}")
      end

      private def draw_serve_panel : Nil
        x, y, w, h = serve_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, serve_border_color)
        record_thin_outline("panel.serve.border", x, y, w, h)

        # The title names the panel's three verbs, in Paul's words: "it
        # either starts or pulls from an address" (#434), and Send beside
        # Pull (REVIEW note 1317, item 1 and Revision 1).
        title = "Serve, pull or send"
        draw_text(title, x + SERVE_PANEL_PAD, y + 5, MENU_FONT_SIZE, Palette.text)
        @serve_title_drawn = title
        draw_hrule(x + 1, y + SERVE_TITLE_H, w - 2, serve_border_color)

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        text_w = w - 2 * SERVE_PANEL_PAD
        # The button is anchored to the panel bottom (`y + h`) rather
        # than flowed after the content, so it sits still while the
        # running half grows a line. What the halves return is read only
        # to measure the band's contents for the scroll.
        #
        # At `SERVE_PANEL_MAX_H` the band is 530px, and the stopped half
        # with three rows of the list takes 429 (`disc-lan`, measured
        # 2026-10-17). It does not fit at 500x300 (plan 285): 178px of
        # band against 340 of contents on the list's first look
        # (`serve-small-window`), and more rows or the running half add
        # to that. So the middle is clipped to the band and scrolls; the
        # title and the buttons do not move.
        draw_serve_band(x, y, w, text_w)

        # **Every button, always, side by side** -- Paul's own words are
        # "when I serve that modal provides a start or pull button", and
        # Send sits beside Pull (REVIEW note 1317, item 1). None may hide
        # another. One button whose label changed with whether the address
        # field had text would be #403's shape: a control that lies about
        # which state you are in.
        #
        # Serving and pulling at once is a real state rather than an
        # error -- the host is a `spawn`ed fiber and a fetch is another --
        # so a fetch disables nothing but Send. A send greys Start and
        # Pull, as send-sending draws it.
        draw_serve_buttons(x, y, h, text_w)
      end

      # The panel's middle, between the title rule and the buttons:
      # clipped to the band, placed at this frame's offset, measured for
      # the next one, with Settings' bar when it does not fit.
      private def draw_serve_band(x : Int32, y : Int32, w : Int32, text_w : Int32) : Nil
        band_top, band_h = serve_scroll_band
        scroll = serve_scroll
        off = scroll.offset
        content_top = y + SERVE_TITLE_H + SERVE_PANEL_PAD

        # Raygui hit-tests a control wherever it is drawn, clipped or
        # not, so a checkbox scrolled under the title would still take a
        # press there. Locked while the pointer is outside the band, which
        # is where every hidden part is. A frozen draw (Decorate) already
        # holds the lock for its whole length, and this must not release
        # it.
        lock = !Raygui.is_locked? && !serve_pointer_in_band?
        Raygui.lock if lock
        Raylib.begin_scissor_mode(x + 1, band_top, w - 2, band_h)

        row = content_top - off
        @serve_words_drawn = nil
        @serve_code_drawn = @serve_asked_drawn = @serve_code_button = nil
        sign_key_undrawn!
        row = if host = @serve_host
                draw_serve_running(x, row, text_w, host)
              else
                draw_serve_stopped(x, row, text_w)
              end

        # The two halves of one idea -- a connection between two
        # notebooks -- separated by a rule rather than by a mode. Above
        # it, what this machine offers; below it, what it can reach.
        row += SERVE_PANEL_PAD // 2
        draw_hrule(x + SERVE_PANEL_PAD, row, text_w, serve_border_color)
        row += SERVE_PANEL_PAD
        # The fields first, then the list of burls on this network (plan
        # 411, D1-2 frame 08 Revision 2, approved by Paul 2026-10-17): rows
        # coming and going, and the box turning into an explanation, move
        # nothing above them, so the field being typed into stays put.
        row = draw_pull_section(x + SERVE_PANEL_PAD, row, text_w)
        # Pairing (plan 411, SLICE ID1-PAIR): the waiting lines in the
        # list's place while this machine waits, and on home the requests
        # and the machines it admits by signature, above the list.
        row, list_hidden = draw_pair_section(x + SERVE_PANEL_PAD, row, text_w)
        row = draw_disc_list(x + SERVE_PANEL_PAD, row, text_w) unless list_hidden

        Raylib.end_scissor_mode
        Raygui.unlock if lock

        # Measured in content coordinates, so the next frame's clamp and
        # bar describe what was drawn here.
        @serve_scroll_total = row + off - band_top + SERVE_PANEL_PAD // 2
        @serve_scroll = @serve_scroll.clamp(0, {@serve_scroll_total - band_h, 0}.max)
        seen = focused_field.try { |f| {@pull_focus, f.text, f.caret, f.anchor} }
        reveal_serve_focus! if (was = @serve_field_seen) && seen != was
        @serve_field_seen = seen
        reveal_serve_field!(off, band_top, band_h)

        # Settings' bar, in the panel's right margin, so no control moves
        # when it appears. Drawn from this frame's scroll, the one the
        # contents above were placed by.
        if scroll.scrolls?
          draw_panel_scrollbar(x + w - SERVE_SCROLLBAR_W - 2, band_top + 2,
            SERVE_SCROLLBAR_W, band_h - 4, scroll.thumb(band_h - 4))
        end
      end

      # Tab's half of the scroll: once the draw has said where the
      # focused field is, scroll just far enough to show it, with half a
      # pad of room either side. Read by the next frame, like the wheel.
      #
      # A click on a row of the list reveals more: from the address label
      # down, so the address the click filled is in view with the code
      # field the keyboard moved to (plan 411, D1-2 frame 08 Revision 2
      # item 3, Paul chose A 2026-10-17). Both fields are above the list,
      # so in a small window this scrolls up, and the row clicked leaves.
      private def reveal_serve_field!(off : Int32, band_top : Int32, band_h : Int32) : Nil
        return unless @serve_reveal_focus
        @serve_reveal_focus = false
        from_label = @serve_reveal_address
        @serve_reveal_address = false
        return unless field_y = @serve_reveal_row_y || @pull_focused_field_y
        @serve_reveal_row_y = nil
        # Measured against the WANTED offset, not this frame's: on the
        # panel's first frame nothing is measured yet and `off` is 0, so a
        # script's scroll steps would otherwise be undone by the reveal.
        cur = @serve_scroll
        first_y = (from_label ? @pull_url_label_y : nil) || field_y
        top = first_y + off - band_top - SERVE_PANEL_PAD // 2
        # With the warning about a web server under the fields, down to its
        # last line, and the field stays in view.
        last_y = {field_y + PULL_FIELD_H, @web_server_bottom || 0}.max
        bottom = last_y + off - band_top + SERVE_PANEL_PAD // 2
        want = if top < cur
                 top
               elsif bottom > cur + band_h
                 {bottom - band_h, top}.min
               else
                 cur
               end
        @serve_scroll = want.clamp(0, {@serve_scroll_total - band_h, 0}.max)
      end

      # The labels as drawn this frame, `!` marking a greyed button and `~`
      # a label standing where a button was, for the manifest's `send` key.
      @serve_buttons_drawn = [] of String
      # The panel's title as drawn this frame, for the same key.
      @serve_title_drawn : String = ""

      # Raygui's button, greyed when `enabled` is false. A greyed button
      # takes no click, so its action is never called.
      private def serve_button(rect : Raylib::Rectangle, label : String, action : String,
                               enabled : Bool = true) : Nil
        @serve_buttons_drawn << (enabled ? label : "!#{label}")
        Raygui.set_state(Raygui::State::Disabled.value) unless enabled
        clicked = Raygui.button(rect, label) != 0
        Raygui.set_state(Raygui::State::Normal.value) unless enabled
        @actions[action].call if clicked && enabled
      end

      private def serve_button_label(rect : Raylib::Rectangle, label : String) : Nil
        @serve_buttons_drawn << "~#{label}"
        Raygui.label(rect, label)
      end

      private def draw_serve_buttons(x : Int32, y : Int32, h : Int32, text_w : Int32) : Nil
        @serve_buttons_drawn = [] of String
        button_y = y + h - SERVE_PANEL_PAD - SERVE_BUTTON_H
        # Four buttons in equal parts of the row between their gaps, Pair
        # the fourth (pair-client, REVIEW 1557: "The buttons are narrowed
        # to fit"). Send's row was 120, 110 and 170 of 400 before Pair.
        room = text_w - 3 * SERVE_PANEL_PAD
        quarter = room // 4
        widths = {quarter, quarter, quarter, room - 3 * quarter}
        left = x + SERVE_PANEL_PAD
        serve_btn, pull_btn, send_btn, pair_btn = widths.map do |w|
          rect = Raylib::Rectangle.new(x: left.to_f32, y: button_y.to_f32,
            width: w.to_f32, height: SERVE_BUTTON_H.to_f32)
          left += w + SERVE_PANEL_PAD
          rect
        end
        sending = @send_stage == "sending"
        if @serve_host
          serve_button(serve_btn, "Stop", "serve-stop", !sending)
        else
          serve_button(serve_btn, "Start", "serve-start", !sending)
        end
        # The Pull button's *label* follows the stage rather than its
        # meaning: "Pull" asks the host what a merge would use before a
        # byte moves (ADR-0034 SS5), "Fetch" is the transfer that answer
        # authorises, and while bytes are moving there is nothing for a
        # second press to do. Three labels for one verb's three steps is
        # not the thing #403 warns about -- that is two *different*
        # actions sharing a control.
        case @pull_stage
        when "fetching"
          serve_button_label(pull_btn, @pull_rebuilding ? "rebuilding..." : "fetching...")
        when "related"
          serve_button(pull_btn, "Fetch", "pull-fetch", !sending)
        else
          serve_button(pull_btn, "Pull", "pull-check", !sending)
        end
        # Send's labels follow Pull's: Send asks `/roots`, Send now is the
        # upload that answer authorises (REVIEW note 1317, Revision 1).
        if sending
          serve_button_label(send_btn, "sending...")
        elsif @send_stage == "related"
          serve_button(send_btn, "Send now", "send-now", @pull_stage != "fetching")
        else
          serve_button(send_btn, "Send", "send-check", @pull_stage != "fetching")
        end
        # Pair, and Cancel while home's word is asked for or this machine
        # waits (`#pair_cancellable?`).
        if pair_cancellable?
          serve_button(pair_btn, "Cancel", "pair-cancel")
        else
          serve_button(pair_btn, "Pair", "pair-start", !transfer_running?)
        end
      end

      # The panel's lower half: the address and code to reach, whatever
      # the last attempt learned, and any refusal.
      private def draw_pull_section(left : Int32, row : Int32, text_w : Int32) : Int32
        # **The fields are drawn in every stage**, which is the fix for
        # "i cannot change the pull host if it errors" (Paul).
        #
        # A failed fetch used to put the stage back to `"related"` and
        # leave the error beside it -- and `related` drew no fields at
        # all, while `#update_serve` accepted keys only in `"ask"`. So a
        # person holding "connection refused" about a mistyped address
        # could neither see nor edit the address. The property this now
        # satisfies is stronger than a Back button: **an error must never
        # leave somebody somewhere they cannot correct the thing the
        # error is about**, and every one of these errors -- wrong
        # address, wrong code, host gone away -- is corrected by typing
        # in a field.
        row = draw_pull_ask(left, row, text_w)
        row = case @pull_stage
              when "fetching" then draw_pull_fetching(left, row, text_w)
              when "related"  then draw_pull_related(left, row, text_w)
              else                 row
              end
        if message = @pull_error
          Footer.wrap(message, text_w, PULL_REFUSAL_MAX_LINES) { |s|
            measure_text(s, MENU_FONT_SIZE)
          }.each do |chunk|
            draw_text(chunk, left, row, MENU_FONT_SIZE, PULL_ERROR)
            row += PULL_LINE_H
          end
        end
        row = draw_pull_stop(left, row, text_w)
        # Send's lines in the same place, under the fields they read. A
        # check of either gesture clears the other's, so the two never
        # stack (`app_send.cr`).
        draw_send_section(left, row, text_w)
      end

      # The not-yet-serving half of the panel: what pressing "Start"
      # will do, the LAN checkbox, and a refusal if the last attempt
      # failed. Returns the next free row, on `#draw_conflict_side`'s own
      # "each drawer says where the next one starts" shape.
      private def draw_serve_stopped(x : Int32, row : Int32, text_w : Int32) : Int32
        serve_intro_lines.each do |line|
          draw_text(line, x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.muted)
          row += SERVE_LINE_H
        end
        row += SERVE_PANEL_PAD

        lan = @serve_lan
        checkbox = Raylib::Rectangle.new(
          x: (x + SERVE_PANEL_PAD).to_f32, y: row.to_f32,
          width: SERVE_CONTROL_H.to_f32, height: SERVE_CONTROL_H.to_f32)
        # `GuiCheckBox` returns 0 unconditionally in raygui 4.0 and
        # toggles through the pointer instead -- `app_settings.cr`'s own
        # note on this, and the same reason the change is read back by
        # comparison rather than believed from the return value.
        Raygui.check_box(checkbox, Pointer(LibC::Char).null, pointerof(lan))
        if lan != @serve_lan
          @serve_lan = lan
        end
        draw_text("Allow connections from other devices on this network (LAN)",
          x + SERVE_PANEL_PAD + SERVE_CONTROL_H + 6, row + 2,
          MENU_FONT_SIZE, Palette.text)
        row += SERVE_LINE_H + SERVE_PANEL_PAD // 2

        # #448's receive route, its own tick for the reason
        # `@serve_receive` gives: the one above widens who can read, this
        # widens what they can do, and ADR-0034 SS6 makes each of those a
        # separate decision rather than one a person gets by making the
        # other.
        receive = @serve_receive
        receive_box = Raylib::Rectangle.new(
          x: (x + SERVE_PANEL_PAD).to_f32, y: row.to_f32,
          width: SERVE_CONTROL_H.to_f32, height: SERVE_CONTROL_H.to_f32)
        Raygui.check_box(receive_box, Pointer(LibC::Char).null, pointerof(receive))
        if receive != @serve_receive
          @serve_receive = receive
        end
        draw_text(SERVE_RECEIVE_LABEL,
          x + SERVE_PANEL_PAD + SERVE_CONTROL_H + 6, row + 2,
          MENU_FONT_SIZE, Palette.text)
        row += SERVE_LINE_H + SERVE_PANEL_PAD

        if error = @serve_error
          draw_text(Footer.truncate(error, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
            x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, SERVE_ERROR)
          row += SERVE_LINE_H
        end
        row
      end

      # "this machine's words  maple . river . quartz . lantern . fig":
      # this machine's own root, the words its pairing request box labels
      # THIS MACHINE and a machine asking to pair checks, falling back to
      # the shortened fingerprint as `link_words` does. Nil with identity
      # off: there is no root, and nothing can pair with this Serve.
      def serve_words_line(root : Burl::Identity::Root?) : String?
        root.try { |r| "this machine's words  #{link_words(r.fingerprint)}" }
      end

      # The serving half: address, host fingerprint, the rotating code,
      # and the network warning the CLI's own `serve` verb prints when
      # the bind reaches past loopback (ADR-0034's security section made
      # this a bounded claim, not a secret to leave the person to
      # discover).
      private def draw_serve_running(x : Int32, row : Int32, text_w : Int32, host : Burl::Serve::Host) : Int32
        address = host.address
        if address
          reachable = !address.loopback?
          url = "http://#{address.address}:#{address.port}"
          url_line = Footer.truncate("serving #{url}", text_w) { |s| measure_text(s, MENU_FONT_SIZE) }
          @serve_url_target = url
          @serve_url_rect = serve_hit_rect(x + SERVE_PANEL_PAD, row, url_line)
          draw_text(url_line, x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE,
            serve_hot?(@serve_url_rect) ? Palette.link : Palette.text)
          row += SERVE_LINE_H
          if reachable
            draw_text(Footer.truncate(
              "reachable from the network -- browser pages are not encrypted",
              text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
              x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, SERVE_WARNING)
            row += SERVE_LINE_H
          end
          # Said out loud while it is true, for the reason the line above
          # it is: a person handing out a code should be able to see from
          # the panel that the far end can *write*, not only read.
          # `burl-backend serve --receive=true` already prints the same
          # fact on the terminal, and this panel should not be quieter
          # about it than the terminal is.
          if host.receive_enabled?
            draw_text(Footer.truncate(
              SERVE_RECEIVE_RUNNING,
              text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
              x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, SERVE_WARNING)
            row += SERVE_LINE_H
          end
        end
        row += SERVE_PANEL_PAD // 2

        draw_text(Footer.truncate("host #{host.host_key.shown_fingerprint}",
          text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.muted)
        row += SERVE_LINE_H

        # This machine's own words, the ones a machine asking to pair
        # checks against this screen (REVIEW 2558 item 5, Paul: "Home's
        # own words, in place of host words"). The root is the one this
        # Serve answers `GET /pair` with (`home_root` above).
        if words = serve_words_line(link_home)
          words_line = Footer.truncate(words, text_w) { |s| measure_text(s, MENU_FONT_SIZE) }
          draw_text(words_line, x + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.text)
          @serve_words_drawn = words_line
          row += SERVE_LINE_H
        end
        # Whether those words' key has signed for this computer's key, and
        # the button that signs (`app_serve_sign.cr`).
        row = draw_sign_key(x, row, text_w, host)

        draw_serve_code(x, row, text_w, host)
      end

      # The code and Hide while one shows, else Show a code and, after a
      # request from the network, who asked (REVIEW 2939).
      private def draw_serve_code(x : Int32, row : Int32, text_w : Int32, host : Burl::Serve::Host) : Int32
        left = x + SERVE_PANEL_PAD
        gate = host.gate
        return draw_serve_no_code(left, row, text_w, host) unless gate.showing?

        code_line = serve_code_line(gate)
        @serve_code_target = gate.code
        @serve_code_rect = serve_hit_rect(left, row, code_line)
        draw_text(code_line, left, row, MENU_FONT_SIZE,
          serve_hot?(@serve_code_rect) ? Palette.link : Palette.text)
        @serve_code_drawn = code_line
        redraw_next_wall_second
        if gate.on_demand?
          serve_code_button(left + text_w - SERVE_HIDE_W, row, SERVE_HIDE_W, "Hide", "serve-hide-code")
        end
        row += SERVE_LINE_H + SERVE_PANEL_PAD // 2

        lines = [SERVE_READ_ALOUD, SERVE_CHANGES]
        gate.showing_seconds_left.try { |seconds| lines << serve_shows_line(seconds) }
        lines.each { |text| row = draw_serve_note(left, row, text_w, text, Palette.muted) }
        row
      end

      private def draw_serve_no_code(left : Int32, row : Int32, text_w : Int32, host : Burl::Serve::Host) : Int32
        @serve_code_target = nil
        @serve_code_rect = nil
        serve_code_button(left, row, SERVE_SHOW_W, "Show a code", "serve-show-code")
        @serve_code_drawn = SERVE_NO_CODE
        draw_text(SERVE_NO_CODE, left + SERVE_SHOW_W + SERVE_PANEL_PAD, row, MENU_FONT_SIZE, Palette.text)
        row += SERVE_CONTROL_H + SERVE_PANEL_PAD // 2
        row = draw_serve_note(left, row, text_w, SERVE_WHO_NEEDS, Palette.muted)
        if asked = @serve_asked_pinned || host.code_asked
          line = serve_asked_line(asked)
          @serve_asked_drawn = line
          row = draw_serve_note(left, row, text_w, line, Palette.remark)
          row = draw_serve_note(left, row, text_w, SERVE_ASKED_HINT, Palette.muted)
        end
        row
      end

      private def serve_code_button(left : Int32, row : Int32, width : Int32, label : String, action : String) : Nil
        rect = Raylib::Rectangle.new(x: left.to_f32, y: (row - 3).to_f32,
          width: width.to_f32, height: SERVE_CONTROL_H.to_f32)
        @serve_code_button = label
        @actions[action].call if Raygui.button(rect, label) != 0
      end

      private def draw_serve_note(left : Int32, row : Int32, text_w : Int32, text : String, color : Raylib::Color) : Int32
        Footer.wrap(text, text_w, SERVE_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |line|
          draw_text(line, left, row, MENU_FONT_SIZE, color)
          row += SERVE_LINE_H
        end
        row
      end

      def serve_shows_line(seconds : Int32) : String
        minutes = (seconds / 60.0).ceil.to_i
        "Shows for #{minutes} more #{minutes == 1 ? "minute" : "minutes"}, then no code works."
      end

      def serve_asked_line(asked : Burl::Serve::Host::CodeAsk) : String
        "#{asked.address} wants to connect, asked at #{asked.at.to_local.to_s("%H:%M")}."
      end
    end
  end
end
