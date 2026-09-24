require "./app"

module Burl
  module UI
    # **A notebook written by a newer burl, open read-only** (#563,
    # Paul's ruling 2026-09-24).
    #
    # ## What it is for
    #
    # A long-lived `burl-mcp` pinned to an older build used to rewrite a
    # newer notebook backwards into its own serialisation, on open, with
    # nothing on stderr. The backend now refuses that: `Migrate` will not
    # rebuild a live tree whose tag is ahead of this build, and
    # `WriteTransaction` raises `Burl::NewerFileRefused` for every write.
    #
    # This is the half a person sees. Paul chose read-only over refusing
    # the open, so the notebook reads normally -- the tree, the body, the
    # CONTEXT column, search, scrolling, following a link -- and only
    # editing is refused.
    #
    # ## Nothing is greyed, and that is the design rather than a
    # shortcut
    #
    # Greying every edit affordance means enumerating them: typing,
    # Enter, F2, Delete, Tab, the context menu's entries, the file menu,
    # the drawer, the theme editor, guidance, settings, the icon picker,
    # the matrix drag, the checkbox click. That list would be hand-kept
    # and compared to nothing, which is the shape this repo keeps being
    # bitten by -- most recently the twelve separate lists a shard's name
    # has to appear in.
    #
    # So the UI keeps **one** piece of state and no list at all. A
    # gesture runs, the backend refuses it at the chokepoint it already
    # refuses at, and `ui.cr`'s loop turns that one exception into a
    # flash of the banner. An edit affordance added next year is covered
    # the day it is written, because it reaches the same
    # `WriteTransaction`.
    #
    # The cost is honest and worth stating: somebody can click an edit
    # control and see it do nothing but flash, which is slightly worse
    # than a greyed control that never invited the click. That is the
    # price of not maintaining the list.
    class App
      # How long the banner stays in its "you just tried to edit"
      # wording after a refusal, on `#elapsed`'s clock.
      READ_ONLY_FLASH_SECONDS = 1.0

      # When the current flash ends, or nil when the banner is showing
      # its resting sentence.
      #
      # **Every write to this ivar is in this file**, which is
      # `checks.burl-seams`' rule: a second file writing it would raise
      # the shared-state count this project measures, and the flash has
      # no business being set from anywhere but the one rescue that
      # learns about a refusal.
      @read_only_flash_until : Float64? = nil

      # Is this file open read-only because a newer burl wrote it?
      #
      # Read off `SchemaKnowledge`, which computed it once at
      # `Database.open` -- so this is a hash lookup and is safe to call
      # per frame. **Not cached in an ivar here on purpose**: the
      # database can be swapped under a running app (`Save as...`, the
      # #520 handoff), and a cached answer would then describe the file
      # that is no longer open. The lookup is keyed on the pool, so it
      # follows the swap for free.
      def read_only? : Bool
        Burl::SchemaKnowledge.from_the_future?(@db.db)
      end

      # A write was refused because this file is read-only. Called from
      # `ui.cr`'s loop, which is the one place that learns about it.
      def note_read_only_refusal! : Nil
        @read_only_flash_until = elapsed + READ_ONLY_FLASH_SECONDS
      end

      # Is the banner currently showing the refusal wording rather than
      # its resting one?
      def read_only_flashing? : Bool
        return false unless until_at = @read_only_flash_until
        elapsed < until_at
      end

      # The banner's sentence. Two, and which one is showing is the
      # whole of the flash.
      #
      # The resting one says what is true and what to do about it; the
      # flash one answers the gesture that was just made, and its second
      # half -- *nothing was changed* -- is the part that matters, since
      # a control that appears to do nothing is otherwise indistinguishable
      # from one that silently did something.
      def read_only_message : String
        if read_only_flashing?
          "Read-only -- your burl is older than this file. Nothing was changed."
        else
          "Read-only -- this file was written by a newer burl. Upgrade to edit."
        end
      end
    end
  end
end
