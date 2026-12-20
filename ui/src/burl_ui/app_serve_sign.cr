require "./app"
require "./app_jobs"
require "./app_serve"
require "./app_discovery"

module Burl
  module UI
    # "Sign this computer's key" on the running Serve panel (plan 2622,
    # SIGNBTN; frames on note 2738, approved by Paul 2026-12-20).
    #
    # Home's root signs once that this machine serves with its host key
    # (`Burl::Serve::HostStatement`). Until it has, phones and computers
    # paired with this machine stay on the old key. An Accept signs that
    # statement on the way; this button signs it without waiting for one.
    #
    # The line and the button sit under "this machine's words", because
    # they are about the key those words name. They show while Serve runs
    # with identity on and the host holds no statement for this root.
    #
    # The signing runs as a job (`Jobs`, ADR-0051), so the window does not
    # wait on an agent's confirm, a card's touch or a keychain. The job's
    # work reads only what the press copied for it, and its result reaches
    # the panel through the proc the frame runs.
    class App
      SIGN_KEY_JOB        = "sign-key"
      SIGN_KEY_LABEL      = "Sign this computer's key"
      SIGN_KEY_BUSY_LABEL = "Signing..."

      # The four sentences are Paul's (FRAME note 2731's question).
      SIGN_KEY_NOT_SIGNED = "This computer's key is not signed yet. Paired phones and computers use the old key until it is."
      SIGN_KEY_WAITING    = "Waiting for your key. If it asks you to confirm, answer it there."
      SIGN_KEY_SIGNED     = "This computer's key is signed."
      SIGN_KEY_NO         = "Your key did not sign. Nothing changed."
      # No agent, or one that answered nothing: the person was asked nothing,
      # so these say what to do and not "did not sign". Both are as Paul
      # ruled in plan note 2740.
      SIGN_KEY_NO_AGENT = "No ssh-agent is running. Start one and add your key, then press Sign again."
      SIGN_KEY_SILENT   = "ssh-agent did not answer. If it is asking for a passphrase, answer it, then press Sign again."

      # The saved-failed sentence wraps with any reason in it, so it alone
      # may take a third line.
      SIGN_KEY_NOT_SAVED_MAX_LINES = 3

      # The frame no longer waits on this signature, so it gets the
      # terminal's 60 s, not the window's 10 s (`Identity::UI_SIGN_TIMEOUT`).
      SIGN_KEY_TIMEOUT = 60.seconds

      # The button is "Look again"'s height, with 13 px either side of its
      # label, as the frames draw it (`#sign_key_button_w`).
      SIGN_KEY_BUTTON_PAD = 13
      SIGN_KEY_BUTTON_H   = DISC_BUTTON_H
      # From the sentence down to the button, and from the button down to
      # the code line.
      SIGN_KEY_GAP_ABOVE = 2
      SIGN_KEY_GAP_BELOW = 4

      def self.sign_key_locked(name : String) : String
        "#{name}'s key is locked in ssh-agent. Run ssh-add, then retry."
      end

      def self.sign_key_not_saved(reason : String) : String
        "Signed, but the signature could not be saved: #{reason}. Nothing changed."
      end

      enum SignKeyButton
        None
        Press
        Busy
      end

      # What the panel shows under the words line.
      record SignKeyView, line : String, button : SignKeyButton, max_lines : Int32

      # What a signing came to: the statement, or nil with the sentence
      # that says why there is none.
      record SignKeyOutcome, sent : Burl::Serve::HostStatement::Sent?, line : String, max_lines : Int32

      # What the last frame drew, for the manifest: the sentence whole, and
      # the button's label with `!` before a greyed one.
      record SignKeyDrawn, line : String, button : String?

      # The last press's outcome in this Serve session. Stop forgets it.
      @sign_key_outcome : SignKeyOutcome? = nil
      @sign_key_drawn : SignKeyDrawn? = nil
      # A render fixture (`sign-key-pin-<state>`): "signed", "no" or "held".
      @sign_key_pinned : String? = nil

      # The press. Returns at once: the next frame draws the waiting line.
      def sign_key! : Nil
        host = @serve_host || return
        me = link_home || return
        return if @jobs.busy?(SIGN_KEY_JOB) || sign_key_held?(host, me)
        @sign_key_outcome = nil
        pair = host.host_key.pair
        signer = sign_key_signer(me)
        holds = sign_key_agent_holds(me)
        @jobs.submit(SIGN_KEY_JOB) do
          outcome = App.sign_key_work(signer, pair, holds)
          -> { sign_key_landed!(me, pair, outcome) }
        end
        async_changed!
      end

      # The job's work, on the jobs thread. It touches no `App` state and
      # not the `Host`. `HostStatement.load` is the call an Accept makes, so
      # the statement signed and stored is the one an Accept would have made.
      #
      # ssh-agent answers a declined confirm and a key it does not hold the
      # same way, so `holds` asks it which this was.
      def self.sign_key_work(signer : Burl::Identity::Signs, pair : Burl::Serve::HostKeyPair,
                             holds : Proc(Bool)) : SignKeyOutcome
        sent = Burl::Serve::HostStatement.load(signer, pair)
        SignKeyOutcome.new(sent, SIGN_KEY_SIGNED, SERVE_TEXT_MAX_LINES)
      rescue Burl::Identity::KeyNotInAgent
        sign_key_refused(holds.call ? SIGN_KEY_NO : sign_key_locked(signer.root.name))
      rescue Burl::Identity::NoAgent
        sign_key_refused(SIGN_KEY_NO_AGENT)
      rescue Burl::Identity::AgentSilent
        sign_key_refused(SIGN_KEY_SILENT)
      rescue Burl::Identity::SignRefused
        sign_key_refused(SIGN_KEY_NO)
      rescue ex : File::Error | IO::Error
        SignKeyOutcome.new(nil, sign_key_not_saved(ex.message || ex.class.name), SIGN_KEY_NOT_SAVED_MAX_LINES)
      end

      private def self.sign_key_refused(line : String) : SignKeyOutcome
        SignKeyOutcome.new(nil, line, SERVE_TEXT_MAX_LINES)
      end

      # The job's result, on the frame. Serve may have stopped since the
      # press, or stopped and started: the result reaches the host serving
      # now when it serves with the same key for the same root, and nothing
      # otherwise. A statement that was stored stays stored either way, and
      # the next Start reads it.
      private def sign_key_landed!(me : Burl::Identity::Root, pair : Burl::Serve::HostKeyPair,
                                   outcome : SignKeyOutcome) : Nil
        host = @serve_host || return
        return unless host.host_key.pair.fingerprint == pair.fingerprint
        return unless link_home.try(&.fingerprint) == me.fingerprint
        if sent = outcome.sent
          host.host_statement = Burl::Serve::HostStatement::Held.new(me.fingerprint, sent)
        end
        @sign_key_outcome = outcome
      end

      # Stop's half: the signed line and the did-not-sign line last until
      # Serve stops.
      private def sign_key_forget! : Nil
        @sign_key_outcome = nil
      end

      # Sixty seconds for the agent, then the key's file when it has no
      # passphrase, as every signer from the store is.
      private def sign_key_signer(me : Burl::Identity::Root) : Burl::Identity::Signs
        identity_store.signer(me, SIGN_KEY_TIMEOUT)
      end

      # Whether ssh-agent holds `me`'s key, asked on the jobs thread after
      # a refusal.
      private def sign_key_agent_holds(me : Burl::Identity::Root) : Proc(Bool)
        socket = identity_store.agent_socket
        public_key = me.public_key
        -> { Burl::Identity.held_keys(socket).includes?(public_key) }
      end

      private def sign_key_held?(host : Burl::Serve::Host, me : Burl::Identity::Root) : Bool
        host.host_statement.try(&.root) == me.fingerprint
      end

      # What to show under the words line, or nil for nothing: identity is
      # off, or the host holds a statement this button did not make (Start
      # read a stored one, or an Accept signed it).
      def sign_key_view(host : Burl::Serve::Host) : SignKeyView?
        me = link_home || return nil
        case @sign_key_pinned
        when "signed" then return SignKeyView.new(SIGN_KEY_SIGNED, SignKeyButton::None, SERVE_TEXT_MAX_LINES)
        when "no"     then return SignKeyView.new(SIGN_KEY_NO, SignKeyButton::Press, SERVE_TEXT_MAX_LINES)
        when "held"   then return nil
        end
        outcome = @sign_key_outcome
        if outcome && outcome.sent
          return SignKeyView.new(outcome.line, SignKeyButton::None, outcome.max_lines)
        end
        return nil if sign_key_held?(host, me)
        if @jobs.busy?(SIGN_KEY_JOB)
          return SignKeyView.new(SIGN_KEY_WAITING, SignKeyButton::Busy, SERVE_TEXT_MAX_LINES)
        end
        return SignKeyView.new(outcome.line, SignKeyButton::Press, outcome.max_lines) if outcome
        SignKeyView.new(SIGN_KEY_NOT_SIGNED, SignKeyButton::Press, SERVE_TEXT_MAX_LINES)
      end

      # `line` as the panel draws it: wrapped at `text_w`, and cut only past
      # `max_lines`.
      def self.sign_key_lines(line : String, text_w : Int32, max_lines : Int32, & : String -> Int32) : Array(String)
        Footer.wrap(line, text_w, max_lines) { |s| yield s }
      end

      # The sentence, in the words line's ink, then the button. Returns the
      # next free row, as every drawer of this panel does.
      private def draw_sign_key(x : Int32, row : Int32, text_w : Int32, host : Burl::Serve::Host) : Int32
        view = sign_key_view(host) || return row
        left = x + SERVE_PANEL_PAD
        lines = App.sign_key_lines(view.line, text_w, view.max_lines) { |s| measure_text(s, MENU_FONT_SIZE) }
        lines.each do |part|
          draw_text(part, left, row, MENU_FONT_SIZE, Palette.text)
          row += SERVE_LINE_H
        end
        label = draw_sign_key_button(left, row + SIGN_KEY_GAP_ABOVE, view.button)
        @sign_key_drawn = SignKeyDrawn.new(lines.join(' '), label)
        row += SIGN_KEY_GAP_ABOVE + SIGN_KEY_BUTTON_H + SIGN_KEY_GAP_BELOW if label
        row
      end

      # The button's width: its label as raygui will draw it, and the pad
      # either side. raygui draws a button's label in its own font, size and
      # letter spacing, which is wider than this panel's own text, so the
      # width is measured with those, each frame, and a change of font
      # cannot run the label past the button. "Signing..." keeps the width,
      # so nothing beside the button moves on the press.
      private def sign_key_button_w : Int32
        default = Raygui::Control::Default.value
        size = Raygui.get_style(default, Raygui::DefaultProperty::TextSize.value)
        spacing = Raygui.get_style(default, Raygui::DefaultProperty::TextSpacing.value)
        label = Raylib.measure_text_ex(Raygui.get_font, SIGN_KEY_LABEL, size.to_f32, spacing.to_f32).x
        label.ceil.to_i + 2 * SIGN_KEY_BUTTON_PAD
      end

      # The button as the manifest names it, or nil when the state has none.
      # While signing it is drawn by hand in "Look again"'s greys, and not
      # as a raygui button in its disabled state, for the reason
      # `#draw_disc_header` gives: it takes no press.
      private def draw_sign_key_button(left : Int32, top : Int32, button : SignKeyButton) : String?
        button_w = button.none? ? 0 : sign_key_button_w
        case button
        in .none?
          nil
        in .press?
          rect = Raylib::Rectangle.new(x: left.to_f32, y: top.to_f32,
            width: button_w.to_f32, height: SIGN_KEY_BUTTON_H.to_f32)
          @actions["serve-sign-key"].call if Raygui.button(rect, SIGN_KEY_LABEL) != 0
          SIGN_KEY_LABEL
        in .busy?
          Raylib.draw_rectangle(left, top, button_w, SIGN_KEY_BUTTON_H, DISC_GREY_BG)
          draw_thin_outline(left, top, button_w, SIGN_KEY_BUTTON_H, DISC_GREY_RULE)
          width = measure_text(SIGN_KEY_BUSY_LABEL, MENU_FONT_SIZE)
          draw_text(SIGN_KEY_BUSY_LABEL, left + (button_w - width) // 2,
            top + (SIGN_KEY_BUTTON_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, DISC_DIM)
          "!#{SIGN_KEY_BUSY_LABEL}"
        end
      end

      # A frame that draws no running panel drew no line and no button.
      private def sign_key_undrawn! : Nil
        @sign_key_drawn = nil
      end

      # The running panel's part of the manifest: the words line, then the
      # line about this computer's key, whole as drawn, and its button's
      # label, `!` before a greyed one. Each is null when the panel did
      # not draw it.
      private def manifest_serve_running(j : JSON::Builder, words : String?) : Nil
        j.field "serve_words", words
        j.field "serve_sign_line", @sign_key_drawn.try(&.line)
        j.field "serve_sign_button", @sign_key_drawn.try(&.button)
      end

      # `sign-key-pin-signed`, `sign-key-pin-no` and `sign-key-pin-held`:
      # the states no scenario can reach. The harness's root has no private
      # half to sign with, and nobody there can answer no.
      private def run_sign_key_pin(state : String) : Nil
        raise "no sign-key pin #{state.inspect}" unless {"signed", "no", "held"}.includes?(state)
        @sign_key_pinned = state
      end
    end
  end
end
