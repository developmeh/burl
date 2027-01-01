require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # --- Alt+Left out of a same-note follow (plan 188's backlog (b)) ---
      #
      # Slice 3 accepted that following a line in the note already open (a
      # card quoting its own note, or a `burl://note/<id>#<line>` into it)
      # pushed no history, so Alt+Left did nothing and Escape was the only
      # way out of the editor it opened (coordinator, 2026-10-06, (a)).
      # The backlog half, (b): the history remembers a position within a
      # note, so Alt+Left from such a follow goes back to where you were
      # -- the mode, the scroll, and the reading caret.
      #
      # A history entry is a note, and, for a same-note follow, the place
      # in it that was left. A follow into ANOTHER note pushes no place:
      # going back there has always meant selecting it, and still does.
      record NavEntry, note : Int64, place : NavPlace? = nil

      # Where the reader was in the open note. The reading caret's whole
      # state rather than one offset: the caret and its anchor, whose note
      # they are (`@read_caret_note`), the dimmed one an Escape left
      # (`app_read_kept.cr`), and whether the body had the keys. The
      # editor's cursor too, for a follow made from inside the editor,
      # where going back means staying in it.
      record NavPlace,
        mode : Mode,
        scroll : Int32,
        cursor : RaylibWidgets::TextEditor::Pos,
        caret : Int32?, anchor : Int32?, caret_note : Int64?,
        kept_line : {String, Int32}?, kept : Int32?, kept_note : Int64?,
        focus : Bool

      private def nav_place : NavPlace
        NavPlace.new(@mode, @body_scroll.offset, @body_editor.cursor,
          @read_caret, @read_anchor, @read_caret_note,
          @read_kept_line, @read_kept, @read_kept_note, @read_focus)
      end

      # Remembers `place` in `note` on the history, bounded as
      # `#navigate_to!` bounds it.
      private def push_nav_place!(note : Int64, place : NavPlace) : Nil
        @nav_history << NavEntry.new(note, place)
        @nav_history.shift if @nav_history.size > NAV_HISTORY_MAX
      end

      # Back to `place` in the open note. From the editor that is a leave
      # first, through `#leave_body_editor!` like every other way out, so
      # the flush runs; a leave refused under a held lock keeps the editor
      # and returns false, and the caller keeps the entry. A place that
      # was itself in the editor stays in it, with the cursor put back.
      private def return_to_place!(place : NavPlace) : Bool
        if place.mode == Mode::EditBody && @mode == Mode::EditBody
          @body_editor.move_to(place.cursor)
        else
          return false if @mode == Mode::EditBody && !leave_body_editor!
          restore_read_caret!(place.caret, place.anchor, place.caret_note, place.focus)
          restore_read_kept!(place.kept_line, place.kept, place.kept_note)
        end
        @body_scroll.scroll_to(place.scroll)
        true
      end
    end
  end
end
