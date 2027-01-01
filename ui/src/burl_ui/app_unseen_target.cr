require "./app"
require "./unseen_target"

module Burl
  module UI
    @[Part("window")]
    class App
      # Whether the view shows the caret on `line` (0-based, a body line)
      # after a jump there. Always in the editor, whose draw follows its
      # caret. In the reading view: not without caret lines (a calendar, a
      # shown reference, a format with no source map); not in a matrix,
      # which selects lines and never draws a caret (`#draw_read_caret`,
      # #476); and not when the first caret stop at or after the line's
      # start is on a later line, which is a line drawn nowhere.
      private def caret_shown_on?(line : Int32) : Bool
        return true if editing_body?
        return false unless lines = read_caret_lines
        return false if matrix_view?
        body = body_text
        offset = body.split('\n')[0, line].sum { |l| l.size + 1 }
        return false unless stop = read_caret_stop(lines, offset)
        body[0, stop.offset.clamp(0, body.size)].count('\n') == line
      end

      # Call after a jump to `line`. When the view cannot show the caret
      # there, the footer names the item and this returns true; when it
      # can, it says nothing and returns false, so the caller can say its
      # own message. Agreed with burl-bellcaret (TASKCARET), 2026-11-18.
      private def announce_unseen_target(line : Int32, words : String, what : String = "open item", prefix : String? = nil) : Bool
        return false if caret_shown_on?(line)
        say_status!(UnseenTarget.message(what, line, words, prefix))
        true
      end
    end
  end
end
