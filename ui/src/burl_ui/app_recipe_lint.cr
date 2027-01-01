require "./app"

module Burl
  module UI
    # A recipe's lint marks in the body pane (plan 430 slice 2, review
    # 1483 item 6: "As lint-marked draws it: underline, margin bar, and
    # the reason on its own line under the bad line").
    #
    # Each bad span gets a red wavy underline, its line a red bar in the
    # margin left of the text, and the line's reasons are drawn on a row
    # of their own under it, in the chrome font. That row is a
    # `BodyRows` slot: it is not in the buffer, so the caret steps over
    # it and a click on it lands on no text, as the remark cards' rows
    # do. The marks show while reading and while editing a recipe note,
    # and while editing a markdown note's ```recipe fences (its reading
    # view is the structured renderer, which draws none yet).
    #
    # The issues are `Burl::Recipe.lint`'s, the same ones
    # `burl_recipe_lint` answers with, so the app and an agent see one
    # list.
    @[Part("window")]
    class App
      # review 1483's ERR, #C0392B.
      LINT_INK   = Raylib::Color.new(r: 0xC0_u8, g: 0x39_u8, b: 0x2B_u8, a: 255_u8)
      LINT_BAR_W = 3
      # How far right of the bad line's own indent its reason starts.
      LINT_REASON_INDENT = 14

      # Every mark by buffer row, 0-based, and the ones drawn: all but the
      # line being typed (`#refresh_recipe_lint!`).
      @recipe_lint_all = {} of Int32 => Array(Burl::Recipe::Issue)
      @recipe_lint_rows = {} of Int32 => Array(Burl::Recipe::Issue)
      # This frame's reason rows: one slot under each marked line. Written
      # only here.
      @recipe_lint_slots = [] of BodyRows::Slot
      # Each marked line's reasons, wrapped to the pane: one slot row each.
      @recipe_reason_lines = {} of Int32 => Array(String)

      # Whether the open note's body is linted as a recipe in the mode it
      # is shown in now.
      def recipe_lint_shown? : Bool
        @body_format == Burl::Recipe::FORMAT || (@body_format == "markdown" && editing_body?) || todo_lint_shown?
      end

      # Lint mark E (plan 430 slice 6, Paul 2026-10-15; the editing view
      # first, 2026-11-26): a todo.txt line that schedules a recipe this
      # machine has not accepted says so. The reading view is the
      # structured renderer, which draws no reason rows yet (slice 6b).
      def todo_lint_shown? : Bool
        @body_format == "todotxt" && editing_body?
      end

      # Whether this note reserves the body gutter for its lint bars: a
      # recipe note, in every mode, on `#body_gutter_w`'s rule (by format,
      # never mode). A markdown note's fences use the gutter it has.
      def recipe_gutter? : Bool
        @body_format == Burl::Recipe::FORMAT || (todo_lint_shown? && !@recipe_lint_all.empty?) || todo_gutter?
      end

      # The slots `#body_rows` adds after the remark cards'.
      def recipe_lint_slots : Array(BodyRows::Slot)
        @recipe_lint_slots
      end

      def recipe_lint_issues : Array(Burl::Recipe::Issue)
        @recipe_lint_rows.values.flatten + (todo_reading_marks? ? @drawn_todo_marks : [] of Burl::Recipe::Issue)
      end

      # The reason rows the last frame laid out, in either view.
      def recipe_reason_row_count : Int32
        recipe_lint_slots.sum(&.rows) + (todo_reading_marks? ? @drawn_todo_reason_rows : 0)
      end

      # Before the plain path lays the body out: the marks for the text
      # as it is now, and the slots their reasons take. A structured
      # frame calls `#clear_recipe_lint_slots!` instead, because the next
      # frame's click reads the slots the last frame drew.
      private def refresh_recipe_lint! : Nil
        id = @body_note_id
        unless id && recipe_lint_shown?
          clear_recipe_lint!
          return
        end
        text = @body_editor.text
        # A todo.txt line's mark reads which recipes this machine has
        # accepted, which is a row and not a note: the commit count says
        # when it may have changed.
        key = {id, text.hash, todo_lint_shown? ? "#{recipe_inputs(id)}:#{@db.commits}:#{schedule_today}" : recipe_inputs(id)}
        if key != @recipe_kept.lint_key
          # Defensive. Linting resolves the recipe's links through the
          # database's open connection, which keeps working while the
          # notebook is moved away, so no drawn frame raises here (probes,
          # plan 430); `PathEmptyRefused` comes only from a new connection
          # on the empty path. The draw is outside the frame loop's rescue,
          # so if a read here ever needs one: the marks it had stand, and
          # the key stays unset, so it lints again once the notebook is back.
          begin
            issues = if todo_lint_shown?
                       todo_marks_of(text)
                     else
                       recipe_marks(id, text)
                     end
            @recipe_lint_all = issues.group_by { |issue| issue.line - 1 }
            @recipe_kept.lint_key = key
          rescue Burl::PathEmptyRefused
            # Away: the last marks stand (see above).
          end
        end
        # The line being typed is marked once the caret leaves it (review
        # 1483 item 3: "The line will be marked when the caret leaves it"),
        # so a half-typed step is not called wrong while it is written.
        held = editing_body? ? @body_editor.cursor.row : -1
        @recipe_lint_rows = @recipe_lint_all.reject { |row, _| row == held }
        if waiting = recipe_waiting_row(text)
          rest = (@recipe_lint_rows.delete(waiting) || [] of Burl::Recipe::Issue).reject { |issue| issue.info && issue.fix }
          @recipe_lint_rows[waiting] = rest unless rest.empty?
        end
        # First on its row: it says what a run does, and an unused name's
        # note beside it ends in the fix button.
        recipe_nothing_notes.each do |issue|
          row = issue.line - 1
          @recipe_lint_rows[row] = [issue] + (@recipe_lint_rows[row]? || [] of Burl::Recipe::Issue) unless row == held
        end
        @recipe_reason_lines = @recipe_lint_rows.keys.to_h { |row| {row, recipe_reason_lines(row)} }
        @recipe_lint_slots = @recipe_lint_rows.keys.sort!.map do |row|
          BodyRows::Slot.new(after_row: row, rows: @recipe_reason_lines[row].size)
        end
      end

      # The row whose unused names say nothing yet, since the caret is
      # writing below it (`Recipe.waiting_line`). Asked only when an unused
      # name is there, and again only when the text or the caret's row
      # changes. An unused name's note is the one gray note with a fix.
      private def recipe_waiting_row(text : String) : Int32?
        return nil if !editing_body? || todo_lint_shown?
        return nil unless @recipe_lint_rows.values.any?(&.any? { |issue| issue.info && issue.fix })
        key = {text.hash, @body_editor.cursor.row}
        unless key == @recipe_kept.waiting_key
          @recipe_kept.waiting = Burl::Recipe.waiting_line(text, @body_format || "", key[1] + 1).try(&.- 1)
          @recipe_kept.waiting_key = key
        end
        @recipe_kept.waiting
      end

      # The verbs a step in note `id` can name, with that note read as
      # `text`: the linter's and the completer's one vocabulary. It reads
      # every note, so it is read again only when what it reads changes
      # (`#recipe_inputs`) or, for a verb note, its own text does. A
      # recipe's own text names no verb, so typing in one does not re-read
      # the notebook per keystroke, and neither does its own autosave.
      def recipe_vocabulary(id : Int64, text : String) : Burl::Recipe::Vocabulary
        own = Burl::Recipe.verb_body?(text) ? text.hash : 0_u64
        key = {id, own, recipe_inputs(id)}
        if (cached = @recipe_kept.vocab) && key == @recipe_kept.vocab_key
          return cached
        end
        @recipe_kept.vocab_key = key
        @recipe_kept.vocab = Burl::Recipe::Vocabulary.of(@notes, {id, text})
      end

      # `Recipe::Vocabulary.inputs_digest` for note `id`: everything a lint
      # or vocabulary of that note reads besides its own text. Before plan
      # 430's perf item both keys held the commit counts themselves, so the
      # note's own body autosave, which changes nothing they read, re-read
      # every note: 22-46 ms on a 5,000-note notebook (burl-screens).
      #
      # The digest is a query, so it is asked only when the file may have
      # changed: a commit here, or another process's, which moves
      # `@db_data_version` once the app has reloaded. Except for one kind
      # of commit here, below.
      #
      # A change that waits for the write lock is in what `@notes` reads and
      # not in the file, so the last one that waits is part of the answer.
      def recipe_inputs(id : Int64) : String
        now = {id, @db_data_version, @db.commits}
        waiting = @write_queue.try(&.last_seq) || 0_i64
        return @recipe_kept.inputs if now == @recipe_kept.inputs_when && waiting == @recipe_kept.inputs_waiting
        digest = Burl::Recipe::Vocabulary.inputs_digest(@notes, id)
        @recipe_kept.inputs = waiting.zero? ? digest : "#{digest}:#{waiting}"
        @recipe_kept.inputs_waiting = waiting
        @recipe_kept.inputs_when = now
        @recipe_kept.inputs
      end

      # After `#write_body!` committed note `id`'s body. That write
      # changes only `id`'s lines and rich spans, and the digest for `id`
      # leaves out `id`'s body, so a digest that was current just before
      # the write is still current after it: it is carried over the
      # write's commits rather than asked again.
      #
      # Measured (box-perf synth 3, plan 430): on 5,000 notes the digest
      # costs 11-20 ms, because `format`, `stable_id` and `archived` sit
      # after `body` in the row and every row's body is walked to reach
      # them. Without this, the note's own autosave paid that instead of
      # the 24-29 ms re-read it replaced.
      #
      # Carried only when nothing else committed since the digest was
      # taken (`commits_before` is the count it was taken at). A write by
      # another process in between is not seen here, and need not be: it
      # moves `@db_data_version` at the next reload, which no carry
      # touches, and the digest is asked again then.
      def recipe_inputs_body_written!(id : Int64, commits_before : Int64) : Nil
        # A step in this note's own fence reads the headings just saved, which
        # the digest leaves out as this note's own text: lint it again.
        @recipe_kept.lint_key = @recipe_kept.marks_key = nil if @body_format == "markdown" && BodyDisplay.places?(@body_editor.text)
        return unless @recipe_kept.inputs_when == {id, @db_data_version, commits_before}
        @recipe_kept.inputs_when = {id, @db_data_version, @db.commits}
      end

      private def clear_recipe_lint! : Nil
        @recipe_lint_rows = {} of Int32 => Array(Burl::Recipe::Issue)
        @recipe_lint_all = {} of Int32 => Array(Burl::Recipe::Issue)
        @recipe_kept.lint_key = nil
        clear_recipe_lint_slots!
      end

      private def clear_recipe_lint_slots! : Nil
        @recipe_lint_slots = [] of BodyRows::Slot
        @recipe_reason_lines = {} of Int32 => Array(String)
        @drawn_fix_buttons.clear
      end

      # One wrapped segment's marks: the margin bar on the line's first
      # segment, and the underline under each issue's columns that fall
      # in this segment. Columns are the buffer's; `#display_pos` maps
      # them past a hidden link id, as the selection's are.
      private def draw_recipe_lint_segment(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32,
                                           faces : Array({Int32, Int32, Fonts::Face})) : Nil
        issues = @recipe_lint_rows[wl.logical_row]? || return
        draw_recipe_lint_bar(y, recipe_row_ink(wl.logical_row)) if wl.start_col.zero?
        issues.each do |issue|
          next if issue.info
          a = display_pos(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, issue.start)).col
          b = display_pos(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, issue.stop)).col
          from = (a - wl.start_col).clamp(0, wl.text.size)
          to = (b - wl.start_col).clamp(0, wl.text.size)
          next if to <= from
          x0 = body_text_x + prefix_width(wl.text, faces, from)
          x1 = body_text_x + prefix_width(wl.text, faces, to)
          draw_lint_wave(x0, x1, y + {@settings.font_size, ROW_HEIGHT - 3}.min)
        end
      end

      # In the body gutter a recipe note reserves (`#recipe_gutter?`), left
      # of the text. Review 1483's frame put it in the divider's gap, x 381,
      # which is outside the body pane's scissor and its declared region:
      # drawn there it was clipped away. The gutter is where the conflict
      # mark already sits, for the same reason.
      private def draw_recipe_lint_bar(y : Int32, ink : Raylib::Color = LINT_INK) : Nil
        Raylib.draw_rectangle(@body_pane_x + 1, y - 1, LINT_BAR_W, ROW_HEIGHT - 2, ink)
      end

      # A recipe's problems and its information marks together, as the
      # editor draws them.
      #
      # Kept for the bar too, which asks twice in every frame it is drawn. A
      # check of 300 steps takes 17 to 25 ms (2026-12-22). The key is all a
      # check reads: the text, and the notebook by `#recipe_inputs`. That differs
      # from note to note already, so the id is a guard no test can reach.
      private def recipe_marks(id : Int64, text : String) : Array(Burl::Recipe::Issue)
        key = {id, text.hash, recipe_inputs(id)}
        return @recipe_kept.marks if key == @recipe_kept.marks_key
        @recipe_kept.marks = Burl::Recipe.marks(text, @body_format || "", recipe_vocabulary(id, text), id)
        @recipe_kept.marks_key = key
        @recipe_kept.marks
      end

      # The marks that are problems, which the bar counts.
      private def recipe_problem_count(id : Int64, text : String) : Int32
        recipe_marks(id, text).count { |issue| !issue.info }
      end

      # A row whose marks are all information (a note's own verb shadowing a
      # public one) draws its bar and reason in the muted gray, not the red
      # of a problem (Paul, REVIEW 2114 item 2, frame rl2-03).
      private def recipe_row_ink(row : Int32) : Raylib::Color
        issues = @recipe_lint_rows[row]? || return LINT_INK
        return RUN_CHANGED if issues.all?(&.waits)
        issues.all?(&.info) ? Palette.muted : LINT_INK
      end

      # `#draw_squiggle`'s wave in the lint's red.
      private def draw_lint_wave(x0 : Int32, x1 : Int32, top : Int32) : Nil
        x = x0
        while x < x1
          Raylib.draw_rectangle(x, top + SQUIGGLE_WAVE[(x - x0) % SQUIGGLE_WAVE.size], 1, 1, LINT_INK)
          x += 1
        end
      end

      # Where line `row`'s reasons start: past the line's own indent.
      private def recipe_reason_x(row : Int32) : Int32
        line = @body_editor.line(row)
        indent = line.size - line.lstrip.size
        body_text_x + measure_text(line[0, indent], @settings.font_size) + LINT_REASON_INDENT
      end

      # Line `row`'s reasons, joined and wrapped at word breaks to what is
      # left of the pane: one slot row per line, so a long reason (a cycle's
      # spells every verb on it) is read whole, never clipped at the edge.
      private def recipe_reason_lines(row : Int32) : Array(String)
        text = (@recipe_lint_rows[row]? || [] of Burl::Recipe::Issue).map(&.message).join(' ')
        button = recipe_row_fixable?(row) ? FIX_GAP + recipe_fix_button_w(row) : 0
        wrap_lint_reason(text, {body_text_x + body_text_width - recipe_reason_x(row) - button, 80}.max)
      end

      # `text` wrapped at word breaks to `room` pixels in the chrome font:
      # one entry per row. The editing view's reasons and the todo.txt
      # reading view's share it. A reason written as several lines (the
      # clause forms a condition can say, slice RL6) keeps its breaks.
      private def wrap_lint_reason(text : String, room : Int32) : Array(String)
        text.split('\n').flat_map { |part| wrap_lint_line(part, room) }
      end

      private def wrap_lint_line(text : String, room : Int32) : Array(String)
        lines = [""]
        text.split(' ').each do |word|
          trial = lines[-1].empty? ? word : "#{lines[-1]} #{word}"
          if measure_text(trial, MENU_FONT_SIZE) > room && !lines[-1].empty?
            lines << word
          else
            lines[-1] = trial
          end
        end
        lines
      end

      # The reason rows, after the text: each slot row holds one line of
      # its marked line's wrapped reasons, with the margin bar beside it.
      private def draw_recipe_lint_reasons(rows : BodyRows) : Nil
        @drawn_fix_buttons.clear
        first = @body_card_slots.size
        (@body_scroll.offset...{@body_scroll.offset + body_visible_rows, rows.size}.min).each do |v|
          index = rows.slot_index_at(v) || next
          next if index < first
          row = rows.slot_at(v).not_nil!.after_row
          lines = @recipe_reason_lines[row]? || next
          # Which of the slot's rows this is: count back to its first.
          k = 0
          while v - k - 1 >= 0 && rows.slot_index_at(v - k - 1) == index
            k += 1
          end
          text = lines[k]? || next
          y = rows.y_of(v, @body_scroll.offset, body_text_top)
          ink = recipe_row_ink(row)
          draw_recipe_lint_bar(y, ink)
          draw_text(text, recipe_reason_x(row), y + 2, MENU_FONT_SIZE, ink)
          if k == lines.size - 1 && recipe_row_fixable?(row)
            draw_recipe_fix_button(row, recipe_reason_x(row), text, y + 1)
          end
        end
      end
    end
  end
end

require "./app_recipe_fix"
