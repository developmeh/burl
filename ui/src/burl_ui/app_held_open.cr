require "./app"

module Burl
  module UI
    # **A notebook opened while another process holds its write lock:
    # read-only, counting the wait, writable in place when it ends**
    # (Open 360; Paul's rulings on note 257, frames R1c and R2).
    #
    # The backend half is `Burl::Database.open_or_hold` and
    # `#upgrade_if_free!` (`held_open.cr`); this is the half a person
    # sees. It is deliberately small, because the pattern it follows is
    # #563's newer-file mode (`app_read_only.cr`): **no list of edit
    # controls**. A gesture runs, `WriteTransaction` refuses it with
    # `HeldElsewhereRefused`, and `ui.cr` swallows that one class --
    # silently, unlike #563's flash, because Paul ruled that an editing
    # key while read-only is "silently ignored".
    #
    # Two doors are shut here rather than at the chokepoint, and both
    # are the doors #538's archived notes already shut, for the reason
    # they shut them: the edit would otherwise happen in memory, where no
    # write is asked for until a flush. Entering the body editor is
    # undone at the end of `#update` (`@mode = Mode::Tree if ...`), and a
    # rename never starts (`#begin_rename!`). Everything else reaches the
    # database and is refused there.
    @[Part("window")]
    class App
      # How often a held file asks whether the lock has freed, on
      # `#elapsed`'s clock. `Database.write_lock_free?` costs about a
      # millisecond and never waits, so this is about not spending that
      # every frame rather than about blocking; a quarter of a second is
      # well inside the "at once" a person would call it.
      HELD_PROBE_SECONDS = 0.25

      # **Every write to these ivars is in this file** (`checks.burl-seams`).
      #
      # When this app first saw the file held, on `#elapsed`'s clock, or
      # nil when it is not held. The count is measured from here rather
      # than from the process start, which is the same thing on a launch
      # and is also right for a file that becomes held later.
      @held_since : Float64? = nil
      # When the next lock probe is due.
      @held_probe_at : Float64 = 0.0
      # The frame the held file became writable, for R2's transient line.
      @held_writable_frame = -1_000_000
      # The count the footer last drew, so a new second repaints.
      @held_drawn_seconds : Int32? = nil
      # Why this file's upgrade raised, or nil when none has since it was
      # opened (plan 285's backlog, HELDRAISE). While it is set, nothing
      # probes again until a reopen.
      @held_upgrade_failure : String? = nil
      # The reason the next upgrade will raise with instead of upgrading,
      # armed only by the `held-upgrade-fails:` script step, or nil.
      @held_upgrade_fault : String? = nil

      # A render scenario's step, never a person's: the next probe that
      # finds the lock free raises `HeldUpgradeFault` with REASON, so the
      # scenario photographs the footer after a real trip through the
      # probe's rescue.
      HELD_UPGRADE_FAILS_STEP = "held-upgrade-fails:"

      class HeldUpgradeFault < Exception
      end

      private def arm_held_upgrade_fault!(reason : String) : Nil
        @held_upgrade_fault = reason
      end

      # Is this file open read-only because another process holds its
      # write lock? Read off the pool (`SchemaKnowledge`), not cached, for
      # `#read_only?`'s reason: the database can be swapped under a
      # running app, and the answer must follow the swap.
      def held_elsewhere? : Bool
        @db.held?
      end

      # From `#reset_to!`: the count, the probe's cadence and R2's line
      # describe the file being closed. Without this, opening a second
      # held file from a first would carry the first one's count, and a
      # file opened just after the last one became writable would show
      # "writable now" under the wrong name (plan note 284, slice 4).
      private def reset_held_state! : Nil
        @held_since = nil
        @held_probe_at = 0.0
        @held_writable_frame = -1_000_000
        @held_drawn_seconds = nil
        @held_upgrade_failure = nil
      end

      # Why this held file's last upgrade failed, in the raise's own
      # words, or nil.
      def held_upgrade_failure : String?
        @held_upgrade_failure
      end

      # Whole seconds since this app first saw the file held.
      def held_waiting_seconds : Int32
        seconds = (since = @held_since) ? (elapsed - since).floor.to_i : 0
        @held_drawn_seconds = seconds
        seconds
      end

      # Once a frame, from `#update`: start the count, and probe for the
      # lock on `HELD_PROBE_SECONDS`' cadence. When the probe finds it
      # free, `#upgrade_if_free!` makes this same pool writable -- the
      # tree, the open note and its scroll are untouched, which is R2's
      # "the same note stays open at the same scroll" -- and R2's line
      # goes up in the file zone.
      #
      # **An upgrade that raises leaves the window held, not closed**
      # (plan 285's backlog, HELDRAISE). Anything but `SQLITE_BUSY` is
      # re-raised by `Database.upgrade_held`, and nothing in the frame
      # rescues it: a notebook moved away mid-migration, which
      # `#upgrade_if_free!`'s guard narrows but cannot close, used to end
      # the window. The rescue is broad because `upgrade_held` re-holds
      # the pool for every exception before re-raising it, so whatever
      # raised, the window is still a held window reading a held pool.
      #
      # **And after one, it stops probing until a reopen** (burl-p8's
      # ruling, after the "replaced on disk - reopen to edit" precedent).
      # A cause that persists, a migration that always fails or a full
      # disk, would otherwise re-run the whole migration under the write
      # lock four times a second for as long as the window is open.
      private def poll_held_elsewhere! : Nil
        unless held_elsewhere?
          @held_since = nil
          return
        end
        @held_since ||= elapsed
        return if @held_upgrade_failure
        return if elapsed < @held_probe_at
        @held_probe_at = elapsed + HELD_PROBE_SECONDS
        upgraded = begin
          upgrade_held_file!
        rescue ex
          # Said once, here, because the probing stops. The footer shows
          # the reason cut to fit (`#held_failure_text`); this line keeps
          # it whole.
          STDERR.puts "burl: #{@db.path} could not become writable: #{ex.class}: #{ex.message}"
          # `presence`: an empty message is truthy, and would say nothing.
          @held_upgrade_failure = ex.message.presence || ex.class.name
          false
        end
        return unless upgraded
        @held_since = nil
        @held_drawn_seconds = nil
        @held_writable_frame = @frame
      end

      # The upgrade, or the armed fault in its place once the lock is free,
      # which is the only time a real upgrade can raise.
      private def upgrade_held_file! : Bool
        if (reason = @held_upgrade_fault) && Burl::Database.write_lock_free?(@db.path)
          @held_upgrade_fault = nil
          raise HeldUpgradeFault.new(reason)
        end
        @db.upgrade_if_free!
      end

      # The save zone's line after a failed upgrade. The reason is cut so
      # the file zone keeps the notebook's name whole: `Footer.truncate`
      # cuts that zone to a prefix ending in `..`, so the room kept is the
      # name's width with the marker (note 866, item 3). Below that room the
      # reason goes, then the name gives way (`Footer.held_failed`).
      private def held_failure_text(reason : String) : String
        keep_w = measure_text("#{File.basename(@db.path)}..", FOOTER_FONT_SIZE)
        room = FooterSurface.save_room_beside_read_only(@window_w, keep_w, footer_bell_w) do |s|
          measure_text(s, FOOTER_FONT_SIZE)
        end
        Footer.held_failed(reason, room) { |s| measure_text(s, FOOTER_FONT_SIZE) }
      end

      # R2: `burl.burl - writable now` (Paul's neutral wording, Q1), for
      # as long as the other transient lines in the file zone last.
      private def held_notice_text : String?
        return nil if @frame - @held_writable_frame >= LINK_STATUS_FRAMES
        "#{File.basename(@db.path)}#{Footer::SEPARATOR}#{Footer::WRITABLE_NOW}"
      end

      # For `#repaint_hint?`: the count moved on since it was drawn, or
      # R2's line is up. Neither is input, so without this a composited
      # idle window would show them up to `Composite::FLOOR_SECONDS` late.
      private def held_repaint_hint? : Bool
        return true if @frame - @held_writable_frame < LINK_STATUS_FRAMES
        # A failed upgrade's line replaces the count, so nothing draws the
        # count and every frame would otherwise read as one second behind.
        return false if @held_upgrade_failure
        return false unless since = @held_since
        (elapsed - since).floor.to_i != @held_drawn_seconds
      end
    end
  end
end
