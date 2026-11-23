require "burl-backend/burl"
require "./bell_face"

module Burl
  module UI
    # When the Updates view asks for its rows again with nothing written:
    # once a minute, while it shows 'day' or 'week', so a note older than
    # the window leaves it while the view sits idle (burl-support's F3;
    # burl-coordinator, 2026-11-06). Raylib-free, fed the frame's seconds.
    class UpdatesTicker
      PERIOD = 60.0

      @elapsed = 0.0

      # True when a refresh is due. Anything but an open view on a rolling
      # window starts the minute again.
      def tick(seconds : Float64, open : Bool, window : Burl::Updates::Window, filter : Bool) : Bool
        if !open || filter || window.looked? || window.all?
          @elapsed = 0.0
          return false
        end
        @elapsed += seconds
        return false if @elapsed < PERIOD
        @elapsed = 0.0
        true
      end
    end

    # The Updates view's words (plan 369 slice 3): what the full-page view
    # prints, kept apart from the drawing so `updates_face_spec.cr` can read
    # them without raylib, as `BellFace` is for the popup. The rows come
    # from `Burl::Updates`; every time printed is `BellFace.stamp`'s.
    #
    # Each string to its frame: the title and tabs to U6, the filter's
    # title and count line to U8, a window's count line to U9, the empty
    # state to U10, and tracking off to U12. Where no frame drew one, the
    # words were ruled on plan 369 on 2026-11-06.
    module UpdatesFace
      TITLE  = "UPDATES"
      SINCE  = "since"
      FILTER = "? open questions"
      # REVIEW 1522 item 3, frame 369-R2: the remarks chip, and its list's
      # empty sentence.
      REMARKS    = "✎ new remarks"
      NO_REMARKS = "No new remarks."
      FURTHER    = "Look further back:"
      NO_OPEN    = "No open questions."
      STRIP      = "'Since you looked' needs changes tracking, which is off for this notebook."
      TURN_ON    = "Turn it on"
      BACK       = "← Updates"
      ESC_HINT   = "esc"

      # Convert to task... (plan 369 slice 5, REVIEW 1587; frames C3a, C3b, C4).
      OPEN_IT      = "Open it"
      LAST_USED    = "last used"
      CONVERT_FIND = "Find a todo note"
      CONVERT_NEW  = "+ New todo note..."
      CONVERT_HINT = "Enter converts · Esc cancels"
      SORT         = "sort"
      SORT_TIME    = "time"
      SORT_WHO     = "who"

      def self.convert_head(question : String) : String
        "Convert to task: #{question}"
      end

      def self.converted(note_title : String) : String
        "Added a task to #{note_title}"
      end

      # The window tabs, left to right, as U6 labels them.
      TABS = [
        {Burl::Updates::Window::Looked, "you looked"},
        {Burl::Updates::Window::Day, "day"},
        {Burl::Updates::Window::Week, "week"},
        {Burl::Updates::Window::All, "all"},
      ]

      # U8 names the filter in the title, as the search's header names its
      # query.
      def self.title(filter : Bool, remarks : Bool = false) : String
        return "#{TITLE} ?open" if filter
        remarks ? "#{TITLE} ✎new" : TITLE
      end

      # The line under the tabs: U6 since you looked, U9 under a window.
      # 'all' was not drawn; it reads as U8's "any time" does.
      #
      # Since you looked, the new remarks are counted too, when there are
      # any (369-R2's "· 2 new remarks"); a line with none is as it was.
      def self.count_line(window : Burl::Updates::Window, notes : Int32, open : Int32, remarks : Int32 = 0) : String
        changed = "#{plural(notes, "note")} changed"
        case window
        in .looked?
          line = "#{changed} since you looked#{BellFace::SEP}#{plural(open, "open question")}"
          remarks > 0 ? "#{line}#{BellFace::SEP}#{plural(remarks, "new remark")}" : line
        in .day?  then "#{changed} in the last day"
        in .week? then "#{changed} in the last week"
        in .all?  then "#{changed} at any time"
        end
      end

      # The remarks chip's line: how many remarks are new, in how many
      # notes, whenever they were written.
      def self.remarks_line(remarks : Int32, notes : Int32) : String
        "#{plural(remarks, "new remark")} in #{plural(notes, "note")}#{BellFace::SEP}any time"
      end

      # U8's line with the filter on.
      def self.questions_line(open : Int32, notes : Int32) : String
        "#{plural(open, "open question")} in #{plural(notes, "note")}#{BellFace::SEP}any time"
      end

      # U12's line with tracking off and the filter off.
      def self.off_line(open : Int32) : String
        "#{plural(open, "open question")}#{BellFace::SEP}changes are not tracked in this notebook"
      end

      # The empty state's sentence (U10; the others ruled 2026-11-06, P7).
      def self.empty(window : Burl::Updates::Window) : String
        case window
        in .looked? then "Nothing has changed since you looked."
        in .day?    then "Nothing has changed in the last day."
        in .week?   then "Nothing has changed in the last week."
        in .all?    then "Nothing has changed."
        end
      end

      # The windows an empty one offers after "Look further back:": only the
      # wider ones, so 'all' offers none.
      def self.wider(window : Burl::Updates::Window) : Array(Burl::Updates::Window)
        Burl::Updates::Window.values.select { |w| w.value > window.value }
      end

      # What a row says changed, after its time: the line counts since you
      # looked, coloured as the changes view's bars are, and under a window
      # only the word (item 7: counts follow the tab, not the row).
      def self.what(row : Burl::Updates::Row) : Array({String, BellFace::Part?})
        case row.said
        in .counted?
          BellFace.what_parts(row.added, row.changed, row.removed).map { |(text, part)| {text, part.as(BellFace::Part?)} }
        in .changed?  then [{"changed", nil.as(BellFace::Part?)}]
        in .new_note? then [{"new note", nil.as(BellFace::Part?)}]
        in .remarked?
          # 369-R2: "2 new remarks, burl-mcp on lenovo"; a person's remark
          # from another machine names no device id, as its card does not.
          who = row.remark_author.try { |a| person?(a) ? nil : a }
          news = plural(row.remarks, "new remark")
          [{who ? "#{news}, #{who}" : news, BellFace::Part::Remark.as(BellFace::Part?)}]
        end
      end

      # '← Updates' sits this far in from the pane's right edge (U11: 908-998
      # on a pane ending at 1040), and never closer to either edge than the
      # pane's text inset.
      BACK_RIGHT = 42
      BACK_INSET = 16

      # The link's left x in a pane at `pane_x`, `pane_w` wide, for a link
      # `w` wide: U11's place, moved right of the left inset in a narrow
      # pane, and nil in a pane too narrow for the link and both insets
      # (burl-coordinator, 2026-11-06: the link is not offered there, and
      # Esc still goes back).
      def self.back_x(pane_x : Int32, pane_w : Int32, w : Int32) : Int32?
        return nil if pane_w < w + 2 * BACK_INSET
        {pane_x + pane_w - BACK_RIGHT - w, pane_x + BACK_INSET}.max
      end

      # A person's remark: a device id, or this device's own (a scripted
      # one in the render harness), as `App#person?` reads it.
      private def self.person?(author : String) : Bool
        Burl::DeviceId.shaped?(author) || author == Burl::DeviceId.current
      end

      # A writer's heading says how many notes are under it: "· 2 notes".
      def self.notes_count(n : Int32) : String
        "#{BellFace::SEP.strip} #{plural(n, "note")}"
      end

      private def self.plural(n : Int32, word : String) : String
        "#{n} #{word}#{n == 1 ? "" : "s"}"
      end
    end
  end
end
