require "./app"
# A notebook whose reads fail is read only too, for a different reason.
require "./app_damaged"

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
    @[Part("window")]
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
      # Either its live tree is from a newer burl (`NewerFileRefused`), or
      # its schema holds tables or columns this build does not know
      # (`UnknownSchemaRefused`), which in practice is a newer burl's
      # migration. Both refuse every write, so both are read-only here and
      # the footer says the same sentence (plan 285, UNKNOWNSCHEMA).
      #
      # Or a newer burl upgraded it while it was open here, and a write
      # has since been refused for it (BUG STALEUI, plan 284). The open's
      # two answers cannot see that, so this one is learned from the
      # first refusal: until then the window has no way to know, and from
      # then on it says so, as it would had the file been newer at open.
      #
      # Read off `SchemaKnowledge`, which computed the open's two once at
      # `Database.open` and records the refusal when it makes it -- so
      # this is a hash lookup and is safe to call per frame. **Not cached in an ivar here on purpose**: the
      # database can be swapped under a running app (`Save as...`, the
      # #520 handoff), and a cached answer would then describe the file
      # that is no longer open. The lookup is keyed on the pool, so it
      # follows the swap for free.
      def read_only? : Bool
        (newer_burls_file? && !kept_mode?) || unwritable_on_disk?
      end

      # A newer burl owns this file: its live tree, its schema, or an
      # upgrade it made while the file was open here.
      private def newer_burls_file? : Bool
        Burl::SchemaKnowledge.from_the_future?(@db.db) ||
          Burl::SchemaKnowledge.refused_while_open?(@db.db) || unknown_schema?
      end

      # **The window keeps taking typing** (ADR-0070 section 6, plan 2320
      # WLOG-8, STALEUI part 2). A newer burl owns the file, but the file
      # holds this build's write log, so a save, a new note and a rename
      # are kept there for that burl to add (`Burl::KeptInLog`). The
      # window is not read-only: the editor opens, nav and src are as
      # usual, and there is no read-only chip. A newer file without this
      # build's log stays read-only, as before. A lookup per frame, as
      # `#read_only?` is.
      def kept_mode? : Bool
        newer_burls_file? && Burl::SchemaKnowledge.log_writable?(@db.db) && !unwritable_on_disk?
      end

      # When the first change went to the write log in this session, or
      # nil while none has. The save zone says the kept sentence from
      # then on, and WLOG-11's warning counts from the oldest entry.
      # **Every write to these is in this file** (`checks.burl-seams`).
      @kept_since : Time? = nil
      @not_kept_flash_until : Float64? = nil
      getter kept_since : Time?

      # A change went to the write log (`Burl::KeptInLog`): from the
      # body's flush, a new note, a rename, or a quit's last flush.
      def note_kept!(kept : Burl::KeptInLog) : Nil
        @kept_since ||= Time.utc
      end

      # Another notebook replaces this one in the window: what was kept
      # was kept in the one going.
      private def forget_kept! : Nil
        @kept_since = nil
        @not_kept_flash_until = nil
      end

      # Is the save zone flashing `Footer::NOT_KEPT`, for a change refused
      # in kept mode?
      def not_kept_flashing? : Bool
        return false unless until_at = @not_kept_flash_until
        flash_until?(until_at)
      end

      # The save zone's line in kept mode, or nil to fall through to the
      # usual countdown: the flash for a refused change first, then the
      # kept sentence once something has been kept and nothing waits.
      private def kept_save_text : String?
        return nil unless kept_mode?
        return Footer::NOT_KEPT if not_kept_flashing?
        return nil if @body_autosaver.dirty?
        @kept_since ? Footer::KEPT : nil
      end

      # Was this file not writable on disk when it was opened (`chmod 444`,
      # say)? Every write is refused as a held file's is
      # (`Burl::UnwritableRefused`), and the editor does not open, so
      # nothing is typed that could never be saved (RO-CRASH, plan 2320).
      # Read off `SchemaKnowledge` for `#read_only?`'s reason.
      def unwritable_on_disk? : Bool
        Burl::SchemaKnowledge.unwritable?(@db.db)
      end

      # Does this file's schema hold objects this build does not know?
      # The editor does not open on such a file (`#editor_refused?`): every
      # write to it is refused, and text typed into an editor that can
      # never save would be dropped at quit.
      def unknown_schema? : Bool
        !Burl::SchemaKnowledge.unknown_objects_for(@db.db).empty?
      end

      # What the footer actually said this frame, kept for the manifest.
      #
      # **The manifest cannot ask `#read_only?` and this is why.**
      # `#write_manifest` runs *after the window has closed*, which is
      # deliberate and documented (`@body_drawn` keeps its value for the
      # same reason) -- and `Database#close` calls
      # `SchemaKnowledge.forget`, so by then the cached answer is gone
      # and `#read_only?` reports `false` for every file.
      #
      # That was not a theory. The first version emitted `read_only?`
      # live, and a real frame showed the footer reading
      # `read-only: written by a newer burl, upgrade to edit` beside a
      # manifest saying `"read_only": false` -- the two halves of the
      # same frame disagreeing, with the rules half wrong. A scenario
      # asserting `read_only yes` would have failed on a build that was
      # working correctly.
      #
      # So these follow `@footer_save_text`'s contract exactly: recorded
      # at the moment of drawing, reported afterwards, never recomputed.
      @drawn_read_only : Bool = false
      @drawn_read_only_message : String? = nil

      getter? drawn_read_only : Bool
      getter drawn_read_only_message : String?

      # Called from the footer's draw, which is the one place that asks
      # the question for a person to see.
      private def record_read_only_drawn! : Nil
        @drawn_read_only = read_only?
        @drawn_read_only_message = @drawn_read_only ? read_only_message : nil
      end

      # A write was refused because this file is read-only. Called from
      # `ui.cr`'s loop, which is the one place that learns about it.
      #
      # In kept mode the window is not read-only, so the refusal is a
      # change that cannot be kept (a move, a delete, a remark): the save
      # zone flashes `Footer::NOT_KEPT` instead (WLOG-8).
      def note_read_only_refusal! : Nil
        if kept_mode?
          @not_kept_flash_until = elapsed + READ_ONLY_FLASH_SECONDS
        else
          @read_only_flash_until = elapsed + READ_ONLY_FLASH_SECONDS
        end
      end

      # Whether a flash ending at `until_at` still shows. While it does, it
      # names its end as a redraw deadline (plan 1509 IDLECPU): the flash
      # goes on the clock, and nothing else would draw the frame after it.
      private def flash_until?(until_at : Float64) : Bool
        return false unless elapsed < until_at
        redraw_by(until_at)
        true
      end

      # Is the banner currently showing the refusal wording rather than
      # its resting one?
      def read_only_flashing? : Bool
        return false unless until_at = @read_only_flash_until
        flash_until?(until_at)
      end

      # The banner's sentence. Two, and which one is showing is the
      # whole of the flash.
      #
      # The resting one says what is true and what to do about it; the
      # flash one answers the gesture that was just made, and its second
      # half -- *nothing was changed* -- is the part that matters, since
      # a control that appears to do nothing is otherwise indistinguishable
      # from one that silently did something.
      # Paul's wording, 2026-09-24, and **his second answer**: the first
      # was a strip across the top of the window, approved from frames
      # and then reversed -- *"the banner was the wrong choice"*. So
      # this is the whole of what a person sees, and there is no
      # vertical-origin change anywhere in the app.
      #
      # That reversal is worth keeping written down, because the strip
      # looked cheap in a picture and was a ~30-site change to the app's
      # coordinate system once measured. The footer costs one string.
      def read_only_message : String
        return Footer::NOT_WRITABLE if unwritable_on_disk?
        if read_only_flashing?
          "! older burl -- nothing was changed"
        else
          "read-only: written by a newer burl, upgrade to edit"
        end
      end

      # --- plan 285: an archived note, refused with a footer message ----

      # The backend's refusal (`Burl::ReadOnly::Refused`), answered in the
      # footer. `ui.cr` rescues the class at the two places it already
      # rescues `NewerFileRefused` -- the scripted run and the frame loop
      # -- so a write path written next year is answered the day it is
      # written, without a list of edit controls.
      def note_archived_refusal!(refused : Burl::ReadOnly::Refused) : Nil
        write = refused.write
        say_refusal!(write ? Footer.archived_refused(ARCHIVED_VERBS[write], refused.title) : Footer.archive_create_refused)
      end

      # What the footer calls each refused write. Only the refused ones
      # appear in a message; the allowed ones are here so the hash is
      # total over the enum and a new `Write` cannot reach the footer as
      # a missing key.
      ARCHIVED_VERBS = {
        Burl::ReadOnly::Write::Body             => "edit",
        Burl::ReadOnly::Write::Guidance         => "edit guidance",
        Burl::ReadOnly::Write::Attach           => "attach a file",
        Burl::ReadOnly::Write::Rename           => "rename",
        Burl::ReadOnly::Write::MoveWithin       => "move",
        Burl::ReadOnly::Write::MoveOut          => "move",
        Burl::ReadOnly::Write::Delete           => "delete",
        Burl::ReadOnly::Write::Icon             => "change the icon",
        Burl::ReadOnly::Write::Format           => "change the format",
        Burl::ReadOnly::Write::View             => "change the view",
        Burl::ReadOnly::Write::RemoveAttachment => "remove an attachment",
      }

      # Refuses, before it starts, a gesture that would otherwise change
      # the SCREEN ahead of the write -- a table cell edited in place, a
      # task's box ticked in the buffer, the guidance box opened and typed
      # into -- and says whether it did. The backend would refuse the
      # write anyway; this is so the screen never shows an edit the file
      # does not have. An archived note says so in the footer with
      # `verb`. A held file is silent, as every held write is (Open 360,
      # Paul: "silently ignored"), and so is a notebook replaced on disk
      # (plan 285, A1). A notebook whose schema this build does not know
      # flashes the read-only banner, as a refused write to a newer burl's
      # file does (plan 285, UNKNOWNSCHEMA).
      private def gesture_refused?(verb : String) : Bool
        if archived_selection?
          title = @tree.selected_row.try(&.item.title) || ""
          say_refusal!(Footer.archived_refused(verb, title))
          true
        elsif unknown_schema? && !kept_mode?
          note_read_only_refusal!
          true
        else
          held_read_only? || replaced_on_disk? || damaged? || unwritable_on_disk? || @body_unread
        end
      end

      # CONTEXT's "+ add file" on a note the editor refuses -- archived or
      # held -- says why at the click instead of opening a browser whose
      # pick would only be refused afterwards (Paul, in burl, 2026-10-06,
      # plan 285's frame add-file-ro-4). Both kinds speak here, as attach
      # and drop already do (`#attach_refused?`): it is the same gesture
      # one step earlier, with the same words.
      private def add_file_refused? : Bool
        return say_held_record!("File not attached") if held_record_refused?
        return false unless editor_refused?
        say_refusal!(Footer.archived_refused("attach a file", @tree.selected_row.try(&.item.title) || ""))
        true
      end

      # A body flush the backend refused because another program archived
      # the note while this buffer held unsaved typing. The typing is
      # neither written into the archived note nor lost: the whole buffer
      # goes to the clipboard and to a file in the recovered folder, the
      # footer says so in the error ink, and the buffer is reloaded from
      # the file. The clipboard alone was not enough: on X11 it dies with
      # the process, so quitting after the footer lost the text (BUG
      # REFUSEDKEEP, note 822, measured on a real display). The screen then shows what the
      # note holds, and nothing is left pending for an autosave that can
      # only be refused again (the shape of `#drop_remark_for_lost_line!`;
      # burl-ff's break pass on plan 285). The caller leaves `EditBody`;
      # the `@mode` write stays in `app.cr`.
      private def keep_refused_buffer!(refused : Burl::ReadOnly::Refused) : Nil
        # Nothing unsaved, as when a remark's commit flushes
        # unconditionally (burl-ff R1): there is no typing to keep, and
        # the clipboard is the person's, so it is left alone and the
        # footer says only the refusal.
        return note_archived_refusal!(refused) unless @body_autosaver.dirty?
        text = @body_editor.text
        unless text.strip.empty?
          RaylibWidgets::Clipboard.write(text)
          kept = Recovered.write!(@db.path, [Recovered::Entry.new(%(The text of "#{refused.title}"), text)],
            why: Recovered::Why::Archived, archived_title: refused.title)
        end
        say_refusal!(Footer.archived_unsaved(refused.title, kept && Recovered.dir_for_footer))
        @body_autosaver.saved
        reload_body_from_tree!
      end
    end
  end
end
