require "openssl"
require "raylib-cr/raygui"
require "burl-backend/burl/identity_device_signer"
require "burl-backend/burl/identity_link"
require "./app"
require "./write_reason"
require "./footer"

module Burl
  module UI
    # Ending a machine's key from the Identity dialog (plan 411, SLICE F4b,
    # note 1862; frames f4b-r1, f4b-r2, f4b-r4 in REVIEW 1859). A *Revoke...*
    # button on each linked row opens one confirmation over the dialog;
    # *Revoke key* signs through ssh-agent and writes the record
    # (`Link.revoke_key!`). There is no "Ended links" section: a revoked
    # machine's row is gone (`#link_listed` lists linked and pending ones
    # only), and the only trace is on the machine whose own key was ended
    # (frame r4).
    @[Part("identity")]
    class App
      REVOKE_BOX_TOP   = 110
      REVOKE_BOX_H     = 330
      REVOKE_BOX_INSET =  20
      REVOKE_BOX_PAD   =  16
      REVOKE_BTN_Y     = 290
      REVOKE_BTN_H     =  28
      REVOKE_BTN_W     = 130
      REVOKE_CANCEL_W  = 110
      REVOKE_TEXT_SIZE =  13
      REVOKE_BTN_SIZE  =  14
      # The row's button, left of its chip: 80 by 20, ten clear of the
      # "linked" chip (frame f4b-r1).
      LINK_REVOKE_W    = 80
      LINK_REVOKE_H    = 20
      LINK_REVOKE_GAP  = 10
      LINK_LINKED_CHIP = 56
      LINK_ENDED       = Raylib::Color.new(r: 0xb3, g: 0x26, b: 0x1e, a: 0xff)
      LINK_ENDED_BG    = Raylib::Color.new(r: 0xfd, g: 0xec, b: 0xea, a: 0xff)

      # The machine whose key the confirmation is about, by fingerprint:
      # the one the pressed row showed. Nil when no confirmation is open.
      @revoke_target : String? = nil

      def revoke_open? : Bool
        !@revoke_target.nil?
      end

      # A press on a linked row's Revoke... opens the confirmation for the
      # machine that row drew this frame.
      def open_revoke_confirm!(fingerprint : String) : Nil
        identity_say!(nil)
        @revoke_target = fingerprint
      end

      # Escape over the revoke confirmation (F4b): closes the confirmation and
      # leaves the dialog, and does nothing else. True when it did.
      def identity_revoke_escape! : Bool
        return false unless @mode == Mode::Identity && revoke_open?
        cancel_revoke!
        true
      end

      def cancel_revoke! : Nil
        @revoke_target = nil
        identity_say!(nil)
      end

      # The machine the confirmation names, or nil when it is no longer a
      # linked machine in this file (a drain landed under it).
      private def revoke_machine : Burl::Identity::Link::Machine?
        target = @revoke_target || return nil
        link_machines.find { |m| m.fingerprint == target && m.state.linked? }
      end

      # *Revoke key*: signs with this machine's key and writes the row. A
      # refusal (no agent, the key not in it, a locked key, the file busy)
      # keeps the confirmation open with the line saying why, so the same
      # button retries.
      def revoke_confirm! : Nil
        identity_say!(nil)
        machine = revoke_machine
        unless machine
          @revoke_target = nil
          identity_say!(LINK_LIST_CHANGED)
          return
        end
        home = link_home || return
        Burl::WriteTransaction.with_busy_timeout(0) do
          Burl::Identity::Link.revoke_key!(@db.db, identity_store.signer(home), machine.fingerprint)
        end
        link_forget!
        @revoke_target = nil
      rescue ex : Burl::Identity::SignRefused
        identity_say!(sign_refusal_line(ex) || ex.message)
      rescue ex : ArgumentError
        identity_say!(ex.message)
      rescue ex : SQLite3::Exception
        identity_say!(Burl::UI.identity_write_words(Burl::UI.write_reason(ex), "Not revoked: the file is busy. Press Revoke key again."))
      end

      # Who ended this machine's key, by name, or nil when it stands
      # (frame f4b-r4). Read per call from the file: one indexed query per
      # frame on an open dialog.
      def link_home_ended_by : String?
        home = link_home || return nil
        by = Burl::Identity::Link.ended_by(@db.db, home.fingerprint) || return nil
        Burl::Identity::Link.display_name(Burl::Identity.root_name(@db.db, by) || "")
      rescue SQLite3::Exception
        nil
      end

      # The confirmation over the dialog (frame f4b-r2): the dialog dimmed
      # behind it, one box, the sentences, *Revoke key* and *Cancel*.
      private def draw_revoke_overlay(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        machine = revoke_machine
        unless machine
          @revoke_target = nil
          return
        end
        home = link_home
        Raylib.draw_rectangle(x, y, w, h, Raylib::Color.new(r: 0, g: 0, b: 0, a: 89))
        bx, by = x + REVOKE_BOX_INSET, y + REVOKE_BOX_TOP
        bw = w - 2 * REVOKE_BOX_INSET
        Raylib.draw_rectangle(bx, by, bw, REVOKE_BOX_H, Palette.background)
        draw_thin_outline(bx, by, bw, REVOKE_BOX_H, Chrome.border)
        record_thin_outline("panel.identity.revoke_box", bx, by, bw, REVOKE_BOX_H)
        left = bx + REVOKE_BOX_PAD
        text_w = bw - 2 * REVOKE_BOX_PAD
        row = by + 10
        draw_text(Footer.truncate("Revoke #{machine.name}'s key?", text_w) { |s| measure_text(s, LINK_WORDS_SIZE + 1) },
          left, row, LINK_WORDS_SIZE + 1, Palette.text, Fonts::Face::Bold)
        row += 34
        draw_text("What happens:", left, row, REVOKE_TEXT_SIZE, Palette.text, Fonts::Face::Bold)
        row += 22
        file = File.basename(@db.path)
        [
          "Records, signed with #{home.try(&.name) || "this machine"}'s key, that #{machine.name}'s key is ended in #{file}.",
          "Every machine that reads this file stops counting its writes as yours, old and new, and refuses its sync.",
          "The record travels with every copy, so no copy sent back can bring the key back.",
        ].each { |line| row = draw_revoke_bullet(line, left, row, text_w) }
        row += 4
        draw_text("What does not:", left, row, REVOKE_TEXT_SIZE, Palette.text, Fonts::Face::Bold)
        row += 22
        row = draw_revoke_bullet("A copy that has not met the record yet still reads the key as live until a file carrying it reaches it.", left, row, text_w)
        row += 6
        Footer.wrap("It cannot be undone. This key cannot be linked again; #{machine.name} needs a new key to come back.", text_w, 3) { |s| measure_text(s, REVOKE_TEXT_SIZE) }.each do |line|
          draw_text(line, left, row, REVOKE_TEXT_SIZE, LINK_ENDED)
          row += 18
        end
        if error = @identity_error
          Footer.wrap(error, text_w, 2) { |s| measure_text(s, REVOKE_TEXT_SIZE) }.each do |line|
            draw_text(line, left, row + 4, REVOKE_TEXT_SIZE, TRACING_ERROR)
            row += 18
          end
        end
        by_btn = (by + REVOKE_BTN_Y).to_f32
        revoke = Raylib::Rectangle.new(x: left.to_f32, y: by_btn, width: REVOKE_BTN_W.to_f32, height: REVOKE_BTN_H.to_f32)
        cancel = Raylib::Rectangle.new(x: (left + REVOKE_BTN_W + 10).to_f32, y: by_btn, width: REVOKE_CANCEL_W.to_f32, height: REVOKE_BTN_H.to_f32)
        @actions["identity-revoke-confirm"].call if Raygui.button(revoke, "Revoke key") != 0
        @actions["identity-revoke-cancel"].call if Raygui.button(cancel, "Cancel") != 0
      end

      # One "- " bullet, its words wrapped to the box with the dash hanging.
      private def draw_revoke_bullet(text : String, left : Int32, row : Int32, text_w : Int32) : Int32
        draw_text("-", left, row, REVOKE_TEXT_SIZE, Palette.text)
        Footer.wrap(text, text_w - 14, 3) { |s| measure_text(s, REVOKE_TEXT_SIZE) }.each do |line|
          draw_text(line, left + 14, row, REVOKE_TEXT_SIZE, Palette.text)
          row += 18
        end
        row
      end

      # The `ended-by:<name>` script step (F4b, frame f4b-r4): another machine,
      # `name`, with a key minted here and thrown away, links with this one
      # (both halves, this machine's through its key file as no agent reaches
      # the app) and then ends this machine's key. A scenario's `.identity`
      # fixture gives this machine its key. Nothing else in the file changes.
      def script_ended_by!(name : String) : Nil
        home = link_home || raise "ended-by: identity is off for this file"
        key = OpenSSL::PKey::Ed25519.generate
        public_key = key.raw_public_key
        other = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "")
        signer = Burl::Identity::DeviceSigner.new(other, ->(data : Bytes) { key.sign(data) })
        Burl::WriteTransaction.open(@db.db) { |tx| Burl::Identity.record_root!(tx, other) }
        Burl::Identity::Link.sign_half!(@db.db, identity_store.signer(home), other.fingerprint)
        Burl::Identity::Link.sign_half!(@db.db, signer, home.fingerprint)
        Burl::Identity::Link.revoke_key!(@db.db, signer, home.fingerprint)
        link_forget!
      end

      # The Revoke... button on a linked row, left of the chip.
      private def draw_revoke_button(machine : Burl::Identity::Link::Machine, right : Int32, row : Int32) : Nil
        button = Raylib::Rectangle.new(x: (right - LINK_LINKED_CHIP - LINK_REVOKE_GAP - LINK_REVOKE_W).to_f32,
          y: (row - 3).to_f32, width: LINK_REVOKE_W.to_f32, height: LINK_REVOKE_H.to_f32)
        record_region("panel.identity.revoke_button", button.x.to_i, button.y.to_i, LINK_REVOKE_W, LINK_REVOKE_H)
        open_revoke_confirm!(machine.fingerprint) if Raygui.button(button, "Revoke...") != 0
      end
    end
  end
end
