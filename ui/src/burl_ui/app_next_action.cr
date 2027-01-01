require "./app"
require "./next_action"
require "./app_unseen_target"

module Burl
  module UI
    @[Part("window")]
    class App
      # Accel+] and Accel+[ (plan 1501, NEXTACTION; keys ruled
      # 2026-11-18). They take the caret to the next or previous open
      # question or task in the open note. `NextAction` picks the line;
      # this file only finds where the search starts and puts the caret
      # there.
      private def next_action_actions : Hash(String, Proc(Nil))
        verb_table({
          "next-action" => -> { next_action!(true); nil },
          "prev-action" => -> { next_action!(false); nil },
        })
      end

      # The note and line the last jump landed on, for a view with no
      # reading caret to remember it (K1, burl-support's break pass on
      # d96567e4). In a calendar or a shown reference `#jump_to_line!`
      # moves only the editor's cursor, so without this every press
      # started from the top and landed on the same item. Keyed by note,
      # so a press in another note never starts from this one's line.
      @next_action_landed : {Int64, Int32}? = nil

      # Reading view: the reading caret goes to the item and the body
      # takes the keys, as Ctrl+G's `:n` does (`#jump_to_line!`). Editing
      # (the body only): the editor's caret goes to the item. In every
      # other mode, and with no note open, it does nothing. Those are the
      # only two places the key is bound.
      #
      # Where the view cannot show the caret on the item, the footer names
      # the item instead (burl-coordinator's ruling, 2026-11-18).
      private def next_action!(forward : Bool) : Nil
        return unless note_id = @body_note_id
        editing = @mode == Mode::EditBody
        return unless editing || @mode == Mode::Tree
        body = body_text
        items = NextAction.items(body, @body_format)
        target = NextAction.step(items.map(&.[0]), next_action_from(body, editing, forward), forward)
        unless target
          say_status!(NextAction::NONE)
          return
        end
        if editing
          @body_scroll.follow!
          @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(target.line, 0))
        else
          jump_to_line!(target.line + 1)
          @next_action_landed = {note_id, target.line}
        end
        # Where the view cannot show the caret, the footer names the item,
        # keeping the wrap message in front when the search cycled.
        words = items.find { |(at, _)| at == target.line }.try(&.[1]) || ""
        message = NextAction.message(target, forward)
        return if announce_unseen_target(target.line, words, prefix: target.wrapped ? message : nil)
        say_status!(message) if message
      end

      # The line the search starts from, which is never itself a match.
      # In the editor it is the caret's line, and in the reading view the
      # reading caret's. With no reading caret it is the top line on
      # screen, so going forward finds an item on that line and going
      # back does not. A view with no reading caret at all starts from the
      # line the last jump in this note landed on (K1).
      private def next_action_from(body : String, editing : Bool, forward : Bool) : Int32
        return @body_editor.cursor.row if editing
        if caret = read_caret
          return next_action_line_of(body, caret)
        end
        if read_caret_lines.nil? && (landed = @next_action_landed) && landed[0] == @body_note_id
          return landed[1]
        end
        top = next_action_top_line(body)
        return (forward ? -1 : Int32::MAX) unless top
        forward ? top - 1 : top
      end

      # The source line of the first character drawn on the top row of
      # the reading view, or nil when the view has no source map.
      private def next_action_top_line(body : String) : Int32?
        return nil unless lines = read_caret_lines
        start = @body_scroll.offset.clamp(0, lines.size)
        lines[start..].each do |line|
          line.spans.each do |span|
            span.src.try &.each { |offset| return next_action_line_of(body, offset) if offset >= 0 }
          end
        end
        nil
      end

      private def next_action_line_of(body : String, offset : Int32) : Int32
        body[0, offset.clamp(0, body.size)].count('\n')
      end
    end
  end
end
