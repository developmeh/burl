require "./app"

module Burl
  module UI
    # Fixing a recipe's lint marks (plan 430, RECIPEFIX; Paul, REVIEW 2151,
    # frames fix-02 to fix-04). A mark with one right answer -- a line to
    # indent, a meta line to move up, the space before a header, a table
    # to push under its step, a verb's missing clause for an empty list
    # (RL8) -- gets a fix button at the end of its reason, and the RUN bar
    # gets "fix N", which applies them all at once, as go fmt rewrites a
    # file. There is no preview: the reason already says what the fix
    # does. A fix is written as one edit, so Ctrl+Z takes the whole of it
    # back, as it takes back a clicked answer; and like any edit it
    # un-accepts the recipe (item 4).
    @[Part("window")]
    class App
      # The space between a reason's last word and its fix button, and
      # the button's padding either side of its word.
      FIX_GAP  = 10
      FIX_PAD  =  6
      FIX_WORD = "fix"

      # This frame's fix buttons on reason rows, `{x, y, w, h, row}`, with
      # `row` the marked line's 0-based buffer row.
      @drawn_fix_buttons = [] of {Int32, Int32, Int32, Int32, Int32}

      # How many marked lines a fix answers: what "fix N" counts. An unused
      # name's fix changes words, and one with a word of its own chooses what a
      # step finds, so only their own row's button makes those.
      def recipe_fixable_lines : Int32
        @recipe_lint_all.count { |_, issues| issues.any? { |issue| issue.fix && !issue.info && !issue.fix_word } }
      end

      # Whether line `row`'s drawn marks include one with a fix.
      def recipe_row_fixable?(row : Int32) : Bool
        (@recipe_lint_rows[row]? || return false).any?(&.fix)
      end

      # The 1-based lines whose fix button the last frame drew, for the
      # manifest.
      def recipe_fix_button_lines : Array(Int32)
        @drawn_fix_buttons.map { |b| b[4] + 1 }.uniq!.sort!
      end

      # What the fix button of line `row` says, or nil when it has none.
      def recipe_fix_word(row : Int32) : String?
        fix = row_fixes(row).first? || return nil
        fix.fix_word || FIX_WORD
      end

      # The marks a row's button fixes. Where one has a word of its own, those
      # alone: that fix chooses something, and the button says what, so the row's
      # other fixes wait for the next look.
      private def row_fixes(row : Int32) : Array(Burl::Recipe::Issue)
        fixes = @recipe_lint_all[row]?.try(&.select(&.fix)) || [] of Burl::Recipe::Issue
        chosen = fixes.select(&.fix_word)
        chosen.empty? ? fixes : chosen
      end

      # The width of a fix button.
      def recipe_fix_button_w(row : Int32) : Int32
        measure_text(recipe_fix_word(row) || FIX_WORD, MENU_FONT_SIZE) + 2 * FIX_PAD
      end

      # "fix N" on the RUN bar: every fix, until none is left. Read from
      # the text, not the drawn marks, so a script that runs it before any
      # frame has drawn them fixes the same lines.
      def recipe_fix_all! : Nil
        return if !recipe_lint_shown? || recipe_fix_refused?
        before = body_text
        format = @body_format || ""
        lines = Burl::Recipe.fixable_lines(before, format).size
        return if lines.zero?
        write_recipe_fix!(before, Burl::Recipe.fixed_shape(before, format), lines)
      end

      # A reason row's fix button: line `row`'s fixes alone.
      def recipe_fix_row!(row : Int32) : Nil
        return if recipe_fix_refused?
        edits = row_fixes(row).compact_map(&.fix)
        return if edits.empty?
        before = body_text
        write_recipe_fix!(before, BurlRecipe::Fix.shape(before, edits), 1)
      end

      # A click on a fix button as the last frame drew it. True when the
      # click was one.
      def recipe_fix_clicked!(px : Int32, py : Int32) : Bool
        hit = recipe_fix_button_at(px, py) || return false
        recipe_fix_row!(hit[4])
        true
      end

      # The fix button under (px, py) as the last frame drew it, or nil. The
      # editor's press router asks it too (BARHIT-SIBLINGS): the button sits
      # in the text, so without it a real press in the editor placed the caret.
      def recipe_fix_button_at(px : Int32, py : Int32) : {Int32, Int32, Int32, Int32, Int32}?
        @drawn_fix_buttons.find { |x, y, w, h, _| px >= x && px < x + w && py >= y && py < y + h }
      end

      # A fix is a write: refused where a typed edit would be.
      private def recipe_fix_refused? : Bool
        gesture_refused?("fix a recipe")
      end

      # A fix's result written over `before` as one edit (`shape`: each of
      # its lines names the row of `before` it came from, or nil for one the
      # fix added). A fix that only moves and indents lines is written row
      # by row; the one that adds a verb's empty clause (RL8) is written
      # as a reshape. Either way it is remembered as the newest answer, so
      # Ctrl+Z in the reading view takes it back.
      private def write_recipe_fix!(before : String, shape : BurlRecipe::Fix::Shape, lines : Int32) : Nil
        old = before.split('\n')
        return if BurlRecipe::Fix.lines(shape) == before
        if shape.size == old.size && shape.each_with_index.all? { |(row, _), i| row == i }
          edits = (0...old.size).compact_map { |i| old[i] == shape[i][1] ? nil : BurlMd::Edit.new(i, old[i], shape[i][1]) }
          return unless write_question_edits!(before, edits, answer: true, what: "fix")
        else
          return unless write_reshape!(before, shape, answer: true, what: "fix")
        end
        say_status!(Footer.recipe_fixed(lines))
      end

      # The fix button after a reason's last row, when its line has a fix.
      private def draw_recipe_fix_button(row : Int32, text_x : Int32, text : String, y : Int32) : Nil
        x = text_x + measure_text(text, MENU_FONT_SIZE) + FIX_GAP
        w = recipe_fix_button_w(row)
        h = ROW_HEIGHT - 4
        Raylib.draw_rectangle(x, y, w, h, RUN_BUTTON_BG)
        draw_text(recipe_fix_word(row) || FIX_WORD, x + FIX_PAD, y + 1, MENU_FONT_SIZE, Chrome.ink)
        record_region("body.recipe_fix", x, y, w, h)
        @drawn_fix_buttons << {x, y, w, h, row}
      end
    end
  end
end
