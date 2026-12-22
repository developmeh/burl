require "./app"

module Burl
  module UI
    # Which due todo.txt lines start their recipe by themselves, as the
    # window has it (Paul, REVIEW 2894): a line typed or changed here is the
    # person's, and any other is drawn as waiting, with a button that runs it.
    # What a record says and when it counts is `Recipe::TodoLines`'.
    class App
      TODO_RUN_WORD = "run"

      # The named action of the run button under task `index`.
      def self.todo_run_action(index : Int32) : String
        "todo-run:#{index}"
      end

      # --- the mark -------------------------------------------------------

      # Every mark of todo.txt `text`, in either view: the lines whose recipe
      # is not accepted, and the due ones that wait for a press. A line with
      # the first has no use for the second.
      private def todo_marks_of(text : String) : Array(Burl::Recipe::Issue)
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        marks = Burl::Recipe::TodoLint.check(text, @notes, acceptance)
        waiting = Burl::Recipe::TodoLint.waiting(text, saved_line_ids, @notes, acceptance, schedule_today)
        marks + waiting.reject { |mark| marks.any? { |other| other.line == mark.line } }
      end

      private def schedule_today : String
        schedule_now.to_s("%F")
      end

      # Each buffer line's id, or nil where the notebook does not hold the
      # line as it reads here: an edit gets its record when it is saved, so
      # until then it has no mark.
      private def saved_line_ids : Array(String?)
        saved = @body_base.to_h { |block| {block.stable_id, block.text} }
        Array(String?).new(@body_editor.line_count) do |row|
          id = @body_editor.line_id(row)
          id if id && saved[id]? == @body_editor.line(row)
        end
      end

      def todo_run_button_w : Int32
        measure_text(TODO_RUN_WORD, MENU_FONT_SIZE) + 2 * FIX_PAD
      end

      # `line`, a mark's last reason row, with the run button after its words:
      # a box that takes the click, and the word drawn over it.
      private def with_todo_run_button(line : StyledLine, index : Int32) : StyledLine
        reason = line.spans.last
        x = LINT_REASON_INDENT + measure_text(reason.text, MENU_FONT_SIZE) + FIX_GAP
        action = index < MAX_TODO_TOGGLES ? App.todo_run_action(index) : nil
        line.copy_with(spans: line.spans + [
          StyledSpan.new("", RUN_BUTTON_BG, MENU_FONT_SIZE, x: x, action: action,
            box: SpanBox.new(dy: -1, w: todo_run_button_w, h: ROW_HEIGHT - 2)),
          StyledSpan.new(TODO_RUN_WORD, Chrome.ink, MENU_FONT_SIZE, x: x + FIX_PAD, dy: 1),
        ])
      end

      # --- the press ------------------------------------------------------

      # The run button under task `index` (frame due-2): the line is the
      # person's from now on, and the due-check starts it at once, as it
      # would have by itself. Only a line that is drawn as waiting: no name
      # reaches one that is not (`#build_actions`' rule).
      def run_waiting_todo!(index : Int32) : Nil
        return if gesture_refused?("run a recipe")
        return unless todo_reading_marks[index]?.try(&.waits) && (row = todo_row_at(index))
        id = @body_editor.line_id(row) || return
        acceptance = Burl::Recipe::Acceptance.new(@db.db, @notes)
        shown = acceptance.lines.parts(@body_editor.line(row)) || return
        flush_body! if @body_autosaver.dirty?
        pressed = refusing("run the recipe") do
          Burl::Recipe::TodoSchedule.press!(@notes, acceptance, id, shown.digest)
          @tail_autosaver.edited
        end
        # Refused, so nothing is recorded. Otherwise the line runs if it still
        # asked for what was drawn, and the pane shows what it says now.
        return unless pressed
        run_pressed_due!
      end

      # The notebook the footer has said it of, so it says it once.
      @todo_unrecorded_said : String? = nil

      # After a due-check, so only where the notebook can be written: the
      # upgrade pass failed when it was opened, and the lines that were there
      # wait until an opening makes it.
      private def say_todo_lines_unrecorded! : Nil
        return if @todo_unrecorded_said == @db.path || !todo_line_records.pass_due?
        @todo_unrecorded_said = @db.path
        say_status!(Footer::TODO_LINES_UNRECORDED)
      end

      # --- what the person wrote --------------------------------------------

      # In `#write_body!`'s window, after the text: the lines of a todo.txt
      # note this save changed. A line counts only where the note holds it as
      # the buffer does, so one a merge gave another writer's text does not.
      private def record_edited_todo_lines!(merge : Burl::Blocks::BufferMerge) : Nil
        return unless @body_format == "todotxt"
        ids = merge.diverged ? merge.buffer_ids : merge.ids
        kept = merge.blocks.to_h { |block| {block.stable_id, block.text} }
        lines = [] of {String, String}
        ids.each_with_index do |id, row|
          next if id.nil? || row >= @body_editor.line_count
          text = @body_editor.line(row)
          lines << {id, text} if kept[id]? == text
        end
        todo_line_records.edited!(todo_lines_before, lines)
      end

      # The lines the buffer was loaded with. A note with a body and no line
      # rows has no base, so its lines are given with no id: they are not new.
      private def todo_lines_before : Array({String, String})
        return @body_text_at_load.split('\n').map { |text| {"", text} } if @body_base.empty?
        @body_base.map { |block| {block.stable_id, block.text} }
      end

      private def todo_line_records : Burl::Recipe::TodoLines
        Burl::Recipe::Acceptance.new(@db.db, @notes).lines
      end

      # A tick or untick in TASKS or in an embed's card, which writes past
      # the buffer.
      private def record_ticked_todo_line!(note_id : Int64, result : Burl::TaskWrite::Result) : Nil
        return unless result.status.written? && @notes.find(note_id).try(&.format) == "todotxt"
        was, now, row = result.before, result.after, result.line
        return unless was && now && row
        block = @notes.blocks.of(note_id)[row]? || return
        todo_line_records.wrote!(block.stable_id, was, now) if block.text == now
      rescue Burl::WriteRefused | Burl::QueueAhead
        # The tick is saved and the record is not. The next due-check uses it
        # up (`Recipe::TodoLines#settle!`); an unticked line waits.
      end

      # The saves that wait in the queue: each note's lines before and after,
      # a new line under no id yet. The records are written once the text has
      # landed. A window closed before that leaves the lines waiting.
      @queued_todo_lines = {} of Int64 => {Array({String, String}), Array({String?, String})}

      private def remember_queued_todo_lines!(id : Int64) : Nil
        return unless @body_format == "todotxt"
        lines = (0...@body_editor.line_count).map { |row| {@body_editor.line_id(row), @body_editor.line(row)} }
        @queued_todo_lines[id] = {todo_lines_before, lines}
      end

      # Another notebook opens: these saves are not its notes'.
      private def forget_queued_todo_lines! : Nil
        @queued_todo_lines.clear
      end

      # Once no edit waits in the queue. A new line is found by its text, and only
      # where one line of the note that was not there before reads so.
      private def record_landed_todo_lines! : Nil
        return if @queued_todo_lines.empty?
        queued, @queued_todo_lines = @queued_todo_lines, {} of Int64 => {Array({String, String}), Array({String?, String})}
        queued.each do |note_id, (before, lines)|
          stored = @notes.blocks.of(note_id).map { |block| {block.stable_id, block.text} }
          named = lines.compact_map(&.[0]).to_set.concat(before.map(&.[0]))
          landed = lines.compact_map do |id, text|
            next (stored.includes?({id, text}) ? {id, text} : nil) if id
            fresh = stored.select { |other, now| now == text && !named.includes?(other) }
            fresh[0] if fresh.size == 1
          end
          todo_line_records.edited!(before, landed)
        end
      rescue Burl::WriteRefused | Burl::QueueAhead
        # The lock again: these lines wait for a press.
      end
    end
  end
end
