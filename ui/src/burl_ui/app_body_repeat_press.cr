require "./app"

module Burl
  module UI
    # A second press where the first one was lands where the first one did.
    #
    # Plan 430 backlog (m), burl-support's second break pass: the line
    # being typed in a recipe holds back its lint reason rows, and they
    # come back the frame the caret leaves it, so every line below slides
    # down between a double-click's two presses. The second press, resolved
    # against the moved layout, landed a row off, the two presses named
    # different words, and nothing was selected (recipe-lint-dblclick-frames
    # red, its no-frame control green). The same holds for anything that
    # moves rows between two presses: a remark card, a reason that wraps.
    #
    # So a fresh press within `BODY_PRESS_SLOP` pixels of the last one, and
    # within the double-click window, resolves to the position the last one
    # resolved to, not to whatever text now sits under that pixel. Only
    # while the buffer is unchanged, so a press after typing never lands in
    # text that moved. A press is a person pointing at the same thing
    # twice; what they pointed at the first time is the answer.
    @[Part("window")]
    class App
      BODY_PRESS_SLOP = 3

      @body_press : {Int32, Int32, Time::Instant, UInt64, RaylibWidgets::TextEditor::Pos}? = nil

      private def repeat_body_press(mx : Int32, my : Int32) : RaylibWidgets::TextEditor::Pos?
        last = @body_press || return nil
        lx, ly, at, text_hash, pos = last
        return nil unless (mx - lx).abs <= BODY_PRESS_SLOP && (my - ly).abs <= BODY_PRESS_SLOP
        return nil unless Time.instant - at <= RaylibWidgets::DoubleClick::DEFAULT_WINDOW
        return nil unless @body_editor.text.hash == text_hash
        pos
      end

      private def note_body_press(mx : Int32, my : Int32, pos : RaylibWidgets::TextEditor::Pos) : Nil
        @body_press = {mx, my, Time.instant, @body_editor.text.hash, pos}
      end
    end
  end
end
