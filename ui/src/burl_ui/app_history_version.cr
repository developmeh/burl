module Burl
  module UI
    @[Part("window")]
    class App
      # What an entry of the history panel does (plan 285 HV2, REVIEW
      # 2138): clicking it shows its version in the reading view, read
      # only, under a band with Roll back to this and Back to now (item
      # 2, frame 5); Roll back sets the note's lines back without asking,
      # Ctrl+Z undoes it, and the footer says so (item 3, frame 6);
      # Restore on a deleted child puts it back where it was.

      HISTORY_BAND_ROLL_BACK = "Roll back to this"
      HISTORY_BAND_BACK      = "Back to now"
      HISTORY_BAND_SIZE      = 13
      HISTORY_BAND_BUTTON_H  = 18

      # The entry the reading view shows, its note's id, and its text.
      @history_view : {Burl::NoteHistory::Item, Int64, String}? = nil

      def history_viewing? : Bool
        !@history_view.nil?
      end

      # The version's text while the reading view shows one: what the
      # body's producers draw instead of the buffer (`app_body.cr`).
      def history_view_text : String?
        @history_view.try(&.[2])
      end

      # Moves whenever the view starts, ends or changes entry, for the
      # body's drawing memo.
      def history_view_key : Int64?
        @history_view.try(&.[0].entry.seq)
      end

      def view_history_entry!(item : Burl::NoteHistory::Item) : Nil
        version = item.entry.version || return
        id = @notes.resolve_stable_id(item.entry.note) || return
        blocks = begin
          @notes.blocks_at(id, version)
        rescue Burl::Notes::BaseMismatch
          nil
        end
        return unless blocks
        @history_view = {item, @body_note_id || id, blocks.map(&.text).join('\n')}
      end

      def leave_history_view! : Nil
        @history_view = nil
      end

      # Esc over an old version goes back to now, and does nothing else
      # (frame 5). True when it did.
      def history_escape! : Bool
        return false unless history_viewing?
        leave_history_view!
        true
      end

      # Once a frame: the view ends when the note it was opened over is
      # no longer the one shown, or the body is being edited, so nothing
      # can be typed over an old version.
      def settle_history_view! : Nil
        view = @history_view || return
        leave_history_view! if view[1] != @body_note_id || editing_body?
      end

      def roll_back_history_entry!(item : Burl::NoteHistory::Item) : Nil
        id = @notes.resolve_stable_id(item.entry.note) || return
        note = @notes.find(id) || return
        before = @notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
        refusing("roll back the note") do
          changed = @notes.roll_back!(id, item.entry.seq)
          leave_history_view!
          return unless changed
          @ctl.push_run("history-roll-back",
            undo_it: -> { @notes.set_body_lines(id, before); reload_note_after_virtual_write!(id); nil },
            redo_it: -> { @notes.roll_back!(id, item.entry.seq); reload_note_after_virtual_write!(id); nil })
          reload_note_after_virtual_write!(id)
          say_status!(HistoryWords.rolled_back(note.title, item))
          @tail_autosaver.edited
        end
      end

      def restore_history_entry!(item : Burl::NoteHistory::Item) : Nil
        id = @notes.resolve_stable_id(item.entry.note) || return
        note = @tree.items.find { |n| n.id == id } || return
        refusing("restore the note") do
          restored = @ctl.restore_note!(note)
          say_status!(DeletedWords.restored(note.title, restored.parent_title))
          @tail_autosaver.edited
        end
      end

      # A plain or code note's version, one styled line per line, for the
      # reading view's producer.
      private def history_plain_lines(text : String) : Array(StyledLine)
        text.split('\n').map do |line|
          StyledLine.new([StyledSpan.new(line, Chrome.text, @settings.font_size)], 0)
        end
      end

      # --- the band ---------------------------------------------------------

      def history_band_shown? : Bool
        history_viewing? && path_row_shown?
      end

      def history_band_h : Int32
        history_band_shown? ? ROW_HEIGHT : 0
      end

      def history_band_rows : Int32
        history_band_shown? ? 1 : 0
      end

      def history_band_top : Int32
        conflict_notice_top + conflict_notice_h
      end

      # The band's two buttons, right-aligned: `{x, y, w, h, action}`.
      def history_band_buttons : Array({Int32, Int32, Int32, Int32, String})
        return [] of {Int32, Int32, Int32, Int32, String} unless history_band_shown?
        right = @body_pane_x + @body_pane_width - 8
        y = history_band_top + (history_band_h - HISTORY_BAND_BUTTON_H) // 2
        back_w = measure_text(HISTORY_BAND_BACK, HISTORY_BUTTON_SIZE) + 16
        roll_w = measure_text(HISTORY_BAND_ROLL_BACK, HISTORY_BUTTON_SIZE) + 16
        back_x = right - back_w
        roll_x = back_x - 6 - roll_w
        [{roll_x, y, roll_w, HISTORY_BAND_BUTTON_H, "roll"}, {back_x, y, back_w, HISTORY_BAND_BUTTON_H, "back"}]
      end

      # A press on the band: true when it was one.
      def history_band_press!(px : Int32, py : Int32) : Bool
        hit = history_band_buttons.find { |b| px >= b[0] && px < b[0] + b[2] && py >= b[1] && py < b[1] + b[3] }
        return false unless hit
        view = @history_view || return false
        hit[4] == "roll" ? roll_back_history_entry!(view[0]) : leave_history_view!
        true
      end

      def draw_history_band : Nil
        return unless history_band_shown?
        view = @history_view || return
        x = @body_pane_x
        y = history_band_top
        w = @body_pane_width
        h = history_band_h
        Raylib.draw_rectangle(x, y, w, h, Palette.embed_band)
        Raylib.draw_rectangle(x, y, BODY_MARK_W, h, Palette.muted)
        record_region("body.history_band", x, y, w, h)
        buttons = history_band_buttons
        words = Footer.truncate(HistoryWords.band(view[0]), buttons.first[0] - 8 - (x + 12)) { |s| measure_text(s, HISTORY_BAND_SIZE) }
        draw_text(words, x + 12, y + (h - HISTORY_BAND_SIZE) // 2, HISTORY_BAND_SIZE, Chrome.text)
        buttons.each do |bx, by, bw, bh, action|
          label = action == "roll" ? HISTORY_BAND_ROLL_BACK : HISTORY_BAND_BACK
          Raylib.draw_rectangle(bx, by, bw, bh, Chrome.control)
          lw = measure_text(label, HISTORY_BUTTON_SIZE)
          draw_text(label, bx + (bw - lw) // 2, by + (bh - HISTORY_BUTTON_SIZE) // 2, HISTORY_BUTTON_SIZE, Chrome.text)
        end
      end
    end

    # The words the history's band and footer say (REVIEW 2138, frames 5
    # and 6).
    module HistoryWords
      # "Welcome at 10:42 today, read only". The entry's own title words
      # name the note, quoted for another note than the one selected.
      def self.band(item : Burl::NoteHistory::Item) : String
        words = "#{subject(item)} at #{item.time} #{day(item)}, read only"
        # Roll back sets the lines only (ADR-0067), and a rename entry is
        # where a reader would expect the old title back. Paul chose this
        # clause on 2138 (Q6).
        item.entry.kind == "rename" ? "#{words} #{RENAME_CLAUSE}" : words
      end

      RENAME_CLAUSE = "-- Roll back puts back its text, not its title"

      # "Welcome rolled back to 10:31 -- Ctrl+Z undoes it".
      def self.rolled_back(title : String, item : Burl::NoteHistory::Item) : String
        on = item.day == "TODAY" ? "" : " #{day(item)}"
        "#{title} rolled back to #{item.time}#{on} -- Ctrl+Z undoes it"
      end

      private def self.day(item : Burl::NoteHistory::Item) : String
        case item.day
        when "TODAY"     then "today"
        when "YESTERDAY" then "yesterday"
        else                  "on #{item.day.split(' ').map(&.capitalize).join(' ')}"
        end
      end

      # The note the entry is about, as its title line names it.
      private def self.subject(item : Burl::NoteHistory::Item) : String
        title = item.title
        ["edited", "created", "restored", "moved here", "moved", "deleted", "rolled back"].each do |tail|
          return title.rchop(" #{tail}") if title.ends_with?(" #{tail}")
        end
        title
      end
    end
  end
end
