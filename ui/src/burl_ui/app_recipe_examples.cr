require "./app"

module Burl
  module UI
    # A recipe's examples in the app (plan 430, RL7; REVIEW 2152, frames
    # rl7-02 to rl7-05). "examples (N)" on the RUN bar runs every
    # `Example:` in the note, each on its own samples in a throwaway
    # notebook (`Burl::Recipe::ExampleRun`), and opens the EXAMPLES panel:
    # each example, passed or failed, on the left, and the selected one's
    # failure and the notes it left on the right (item 1, A).
    #
    # Examples run only when pressed (item 3, A). A result kept from
    # before the recipe was edited says so ("before your last edit"), and
    # its marks leave the gutter, since its lines may have moved. A failed
    # example stops nothing (item 4, A): nothing here touches acceptance or
    # the schedule.
    #
    # Results live in memory, one set per recipe note, as runs do, and
    # outlive the panel being closed.
    class App
      # One example's result: its header line, its name, and how it ran.
      record RecipeExampleShown, line : Int32, name : String, result : Burl::Recipe::ExampleRun::Result do
        # Passed: every `Expect` line is true, and the run ran to the end
        # or failed where one said it would.
        def passed? : Bool
          result.passed?
        end
      end

      # The examples of one recipe as they last ran: each result, which one
      # the panel shows, the clock when they ran, and the hash of the text
      # they ran on.
      class RecipeExamples
        property shown = [] of RecipeExampleShown
        property selected = 0
        property ran_at = ""
        property text_hash : UInt64 = 0_u64
      end

      @recipe_examples = {} of Int64 => RecipeExamples

      # Where each example's throwaway notebook goes: the cache directory's
      # examples folder; a spec gives its own.
      property recipe_examples_dir : String = Burl::Recipe::Run::VerbsHost.examples_dir

      # The open recipe's example results, if its examples have run.
      def recipe_examples_state : RecipeExamples?
        @body_note_id.try { |id| @recipe_examples[id]? }
      end

      # The header lines of the open recipe's `Example:` blocks, kept per
      # text: the bar and every row ask on every frame.
      def recipe_example_lines : Array(Int32)
        text = @body_editor.text
        memo = @recipe_example_lines_memo
        return memo[1] if memo && memo[0] == text.hash
        lines = BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(text)).map(&.line)
        @recipe_example_lines_memo = {text.hash, lines}
        lines
      end

      @recipe_example_lines_memo : {UInt64, Array(Int32)}? = nil

      def recipe_example_count : Int32
        recipe_example_lines.size
      end

      # Whether the results were taken from the text the editor holds now.
      def recipe_examples_current?(examples : RecipeExamples) : Bool
        examples.text_hash == @body_editor.text.hash
      end

      # "examples (N)" and the panel's "run again": run every example of
      # the open recipe, as saved, and show the panel. With `only`, the
      # example whose header is that line ("run example"): its result
      # replaces its own among results still current, and stands alone
      # otherwise.
      def recipe_examples!(only : Int32? = nil) : Nil
        return unless recipe_run_bar? && recipe_ready_to_read?
        state = recipe_state!
        return say_status!("A run is paused: continue or stop it first.") if recipe_paused?(state)
        flush_body! if @body_autosaver.dirty?
        id = @body_note_id || return
        note = @notes.find(id) || return
        blocks = BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(note.body))
        blocks.select!(&.line.== only) if only
        return say_status!("This recipe has no examples. Add one under \"Example: <what it shows>\".") if blocks.empty?
        fresh = recipe_examples_run(note, blocks) || return
        examples = recipe_examples_merged(id, fresh, only)
        examples.selected = only ? (examples.shown.index(&.line.== only) || 0) : (examples.shown.index { |e| !e.passed? } || 0)
        @recipe_examples[id] = examples
        state.run = nil
        state.panel = RecipePanel::Examples
      end

      # Each of `blocks` run, in order; nil when one could not be.
      private def recipe_examples_run(note : Burl::Note, blocks : Array(BurlRecipe::Block)) : Array(RecipeExampleShown)?
        vocabulary = recipe_vocabulary(note.id, note.body)
        shown = [] of RecipeExampleShown
        ok = refusing("run the examples") do
          blocks.each do |block|
            result = Burl::Recipe::ExampleRun.new(@notes, vocabulary, note, block.line, recipe_run_day, @recipe_examples_dir).run!
            shown << RecipeExampleShown.new(block.line, block.head, result)
          end
        end
        ok ? shown : nil
      end

      # `fresh` as the note's results: alone, or for one example, in place
      # of that example's among results still current.
      private def recipe_examples_merged(id : Int64, fresh : Array(RecipeExampleShown), only : Int32?) : RecipeExamples
        examples = RecipeExamples.new
        kept = @recipe_examples[id]?
        if only && kept && recipe_examples_current?(kept)
          examples.shown = kept.shown.map { |e| e.line == only ? fresh[0] : e }
          examples.shown << fresh[0] unless kept.shown.any?(&.line.== only)
          examples.shown.sort_by!(&.line)
        else
          examples.shown = fresh
        end
        examples.ran_at = recipe_run_clock
        examples.text_hash = @body_editor.text.hash
        examples
      end

      # "run example" for the example the caret is in: the last header at
      # or above the caret's line.
      def recipe_example_at_caret! : Nil
        line = @body_editor.cursor.row + 1
        header = recipe_example_lines.select(&.<= line).max? || return say_status!("Put the caret in an example to run it.")
        recipe_examples!(header)
      end

      # Up and down in the panel's list.
      def recipe_example_select!(delta : Int32) : Nil
        examples = recipe_examples_state || return
        return unless recipe_run_state.try(&.panel.examples?)
        examples.selected = (examples.selected + delta).clamp(0, examples.shown.size - 1)
      end

      # "2 of 2 passed  .  14:32", and "before your last edit" when the
      # recipe changed since.
      def recipe_examples_summary(examples : RecipeExamples) : String
        failed = examples.shown.count { |e| !e.passed? }
        total = examples.shown.size
        words = failed.zero? ? "#{total} of #{total} passed" : "#{failed} of #{total} failed"
        words += "  .  #{examples.ran_at}"
        recipe_examples_current?(examples) ? words : "#{words}  .  before your last edit"
      end

      # The panel's list, each `{text, ink}`: "ok" or "X", the header's
      # line, and the example's name.
      def recipe_example_list(examples : RecipeExamples) : Array({String, Symbol})
        examples.shown.map do |e|
          {"#{e.passed? ? "ok" : "X"}  line #{e.line}  #{e.name}", e.passed? ? :ok : :fail}
        end
      end

      # The selected example's lines, each `{text, ink}`: its name, why it
      # failed, each `Expect` line and what it found, the notes it left,
      # and where it ran.
      def recipe_example_detail(examples : RecipeExamples) : Array({String, Symbol})
        e = examples.shown[examples.selected]? || return [] of {String, Symbol}
        out = [{"Example: #{e.name}", :bold}] of {String, Symbol}
        recipe_example_failure(e).each { |line| out << line }
        recipe_example_checks(e).each { |line| out << line }
        out << {"", :ink}
        out << {"THIS EXAMPLE'S NOTES  (open one to read it)", :hint}
        e.result.notes.each { |n| out << {"#{n.title}  .  #{n.what}", :next} }
        out << {"(none)", :hint} if e.result.notes.empty?
        out << {"", :ink}
        out << {"Ran on its samples only. Your notes were not changed.", :hint}
        out << {"Its notes stay until this example runs again.", :hint}
        out
      end

      private def recipe_example_failure(e : RecipeExampleShown) : Array({String, Symbol})
        result = e.result
        if reason = result.reason
          return [{reason, :fail}] + result.issues.map { |i| {"line #{i.line}: #{i.message}", :fail} }
        end
        run = result.run || return [] of {String, Symbol}
        failed = run.records.flat_map(&.leaves).find(&.outcome.failed?)
        return [] of {String, Symbol} unless failed
        [{"line #{failed.step.line} failed: #{failed.reason}", e.passed? ? :hint : :fail}]
      end

      # Each `Expect` line, "ok" or "X", its line and its clause as
      # written; under a false one, what was found (frame rl7-04).
      private def recipe_example_checks(e : RecipeExampleShown) : Array({String, Symbol})
        out = [] of {String, Symbol}
        e.result.checks.each do |c|
          out << {"#{c.verdict.truth ? "ok" : "X"}  line #{c.line}  #{c.text}", c.verdict.truth ? :ok : :fail}
          out << {"    #{c.verdict.says}", :fail} unless c.verdict.truth
        end
        out
      end

      # The gutter mark on an `Example:` header, green when it passed and
      # red when it failed, and on each `Expect` line, green when it is
      # true; none once the recipe changed since they ran.
      def recipe_example_mark(line : Int32) : {Raylib::Color, Raylib::Color?}?
        examples = recipe_examples_state || return nil
        return nil unless recipe_examples_current?(examples)
        if e = examples.shown.find(&.line.== line)
          return e.passed? ? {RUN_OK, nil} : {LINT_INK, nil}
        end
        check = examples.shown.flat_map(&.result.checks).find(&.line.== line)
        check.try { |c| c.verdict.truth ? {RUN_OK, nil} : {LINT_INK, nil} }
      end

      # The list and the selected example's lines as this frame drew
      # them, for the manifest, on `@drawn_run_bar`'s terms.
      @drawn_run_examples = [] of String

      private def draw_recipe_examples(top : Int32) : Nil
        @drawn_run_examples = [] of String
        examples = recipe_examples_state || return
        x = @body_pane_x + RUN_PAD
        split = @body_pane_x + @body_pane_width * 43 // 100
        draw_text("EXAMPLES", x, top, MENU_FONT_SIZE, link_picker_detail_color)
        y = top + RUN_DOC_ROW
        recipe_example_list(examples).each_with_index do |(text, ink), i|
          shown = recipe_run_clip(text, split - RUN_PAD * 2 - x)
          @drawn_run_examples << shown
          face = i == examples.selected ? Fonts::Face::Bold : Fonts::Face::Regular
          draw_text(shown, x, y, MENU_FONT_SIZE, recipe_ink(ink), face)
          y += RUN_DOC_ROW
        end
        Raylib.draw_rectangle(split - RUN_PAD, top - 4, 1, content_h - top - RUN_PAD, RC_RULE)
        forget_drawn_example_notes!
        detail = recipe_example_detail(examples)
        note_drawn_run_detail!(detail.map(&.[0]))
        first_note = (detail.index { |t, _| t.starts_with?("THIS EXAMPLE'S NOTES") } || detail.size) + 1
        y = top
        room = @body_pane_x + @body_pane_width - split - RUN_PAD
        detail.each_with_index do |(text, ink), i|
          note = i - first_note
          if ink == :next && note >= 0
            note_drawn_example_note!(split, y, measure_text(text, MENU_FONT_SIZE), note)
          end
          recipe_run_wrap(text, room).each do |piece|
            face = ink == :bold ? Fonts::Face::Bold : Fonts::Face::Regular
            draw_text(piece, split, y, MENU_FONT_SIZE, recipe_ink(ink), face)
            y += RUN_DOC_ROW
          end
          break if y > content_h - RUN_DOC_ROW
        end
      end

      # `text` cut to `room` in the panel's font, ending in "..." when cut.
      def recipe_run_clip(text : String, room : Int32) : String
        return text if measure_text(text, MENU_FONT_SIZE) <= room
        cut = text
        while cut.size > 1 && measure_text("#{cut}...", MENU_FONT_SIZE) > room
          cut = cut[0...-1]
        end
        "#{cut.rstrip}..."
      end
    end
  end
end

module Burl
  module UI
    class App
      RUN_EXAMPLE = "run example"

      # The "run example" buttons the last frame drew, each
      # `{x, y, w, h, header line}`, with that frame's number: a click
      # resolves against what was on screen (rl7-02).
      @drawn_example_buttons = [] of {Int32, Int32, Int32, Int32, Int32}
      @drawn_example_frame = -1
      @example_headers = [] of Int32

      # "run example" at the right end of an `Example:` header's row, on
      # a recipe that shows the RUN bar.
      private def draw_recipe_example_button(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32) : Nil
        if @drawn_example_frame != @frame
          @drawn_example_buttons = [] of {Int32, Int32, Int32, Int32, Int32}
          @drawn_example_frame = @frame
          # Once a frame, not once a row: both read the whole text.
          @example_headers = recipe_run_bar? ? recipe_example_lines : [] of Int32
        end
        return unless wl.start_col.zero?
        line = wl.logical_row + 1
        return unless @example_headers.includes?(line)
        w = measure_text(RUN_EXAMPLE, MENU_FONT_SIZE) + 16
        x = body_text_x + body_text_width - w
        Raylib.draw_rectangle(x, y - 1, w, ROW_HEIGHT - 2, RUN_BUTTON_BG)
        draw_text(RUN_EXAMPLE, x + 8, y + (ROW_HEIGHT - 2 - MENU_FONT_SIZE) // 2 - 1, MENU_FONT_SIZE, Chrome.ink)
        @drawn_example_buttons << {x, y - 1, w, ROW_HEIGHT - 2, line}
      end

      # A click on a drawn "run example": runs that example. True when the
      # click was one.
      def recipe_example_button_clicked!(px : Int32, py : Int32) : Bool
        hit = recipe_example_button_at(px, py) || return false
        recipe_examples!(hit[4])
        true
      end

      # The "run example" button under (px, py) as the last frame drew it, or
      # nil. The editor's press router asks it too (BARHIT-SIBLINGS).
      def recipe_example_button_at(px : Int32, py : Int32) : {Int32, Int32, Int32, Int32, Int32}?
        return nil unless @drawn_example_frame == @frame || @drawn_example_frame == @frame - 1
        @drawn_example_buttons.find { |x, y, w, h, _| px >= x && px < x + w && py >= y && py < y + h }
      end

      # The header lines whose button the last frame drew, for the manifest.
      def recipe_example_buttons_drawn : Array(Int32)
        @drawn_example_buttons.map(&.[4])
      end
    end
  end
end
