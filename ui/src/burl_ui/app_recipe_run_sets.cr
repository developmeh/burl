require "./app"

module Burl
  module UI
    # A set step in the RUN panel (plan 430, RL4; REVIEW 2153, frames
    # rl4-02 to rl4-05): the rows a step is given, as their count and
    # first labels with show all to open them; its changes grouped under
    # each row; and, when one row fails, which row and that the rows
    # before it were not kept either.
    #
    # Detail lines may carry two inks: text after a tab is drawn after the
    # rest, as a link (`show all`, `hide`) or a hint. Lines whose ink is
    # `:cells` or `:cells_hint` are table rows, their tab-separated cells
    # set in columns as wide as the widest cell above or below them.
    @[Part("window")]
    class App
      # How many row labels a closed set shows before ", ...".
      SET_LABELS = 3

      # The words of a set step's failure, in one place, so a change of
      # wording is one line (burl-coordinator, 2026-12-04).
      def self.set_failed_text(line : Int32, row : Int32, reason : String) : String
        "line #{line} failed at row #{row}: #{reason}"
      end

      # One clause: the rows before the failed one are listed under it as
      # not kept, so a second clause naming them adds nothing (Paul,
      # REVIEW 2153 item 4).
      def self.step_unwritten_text(line : Int32) : String
        "Line #{line} wrote nothing."
      end

      # "ROWS FOR LINE 4": what a step is given, above its changes. RL5's
      # task sets read "TASKS FOR LINE 4".
      def self.set_given_text(line : Int32, item_word : String) : String
        "#{item_word.upcase}S FOR LINE #{line}"
      end

      # Paul's REVIEW 2153 item 4: "CHANGES" for the heading, as he
      # approved for RL5's panel (REVIEW 2150 item 4), and the preview's
      # count with nothing after it.
      SET_HEADING     = "CHANGES"
      SET_NOT_KEPT    = "not kept"
      SET_NOTHING_RUN = "Nothing in this run was written."
      # How a row's change is set under the row (drawn 18px in).
      SET_INDENT = "    "

      # A refusal's reason as a set step's row shows it: the step already
      # says nothing was written, so the verb's own "; nothing was made"
      # is not said twice.
      private def set_reason(reason : String) : String
        reason.sub(/; nothing was made\z/, "")
      end

      # Whether `step` is given rows, and so is drawn by this file. A step
      # given tasks is drawn by app_recipe_run_tasks.cr (plan 430, RL5).
      private def set_step?(step : Burl::Recipe::Run::Step) : Bool
        step.slots.any? { |slot, _| slot.kind.rows? }
      end

      # The rows `step` is given, read from the step itself: a preview has
      # no run to ask (found on rl4-preview's first render).
      private def step_rows(step : Burl::Recipe::Run::Step) : BurlRecipe::Rows?
        step.slots.each do |slot, token|
          next unless slot.kind.set? && token.kind.json?
          rows = BurlRecipe::Sets.from_json(token.text)
          return rows.is_a?(BurlRecipe::Rows) ? rows : nil
        end
        nil
      end

      # A row's label as the panel shows it: its first cell, or, when that
      # is blank, "(no <first column>)".
      private def set_label(label : String, rows : BurlRecipe::Rows?) : String
        return label unless label.blank?
        "(no #{rows.try(&.columns.first?) || "label"})"
      end

      # --- preview ----------------------------------------------------------

      # A set step's preview lines: its line and label with the count, then
      # each row with its changes under it, and the template line each row
      # fills (frame rl4-05).
      private def recipe_set_sight_lines(sight : Burl::Recipe::Run::Foresight,
                                         lines : Array({Int32, String, Symbol})) : Nil
        rows = step_rows(sight.step)
        # A step given tasks names each by its text alone (plan 430, RL5).
        tasks = task_set_step?(sight.step)
        n = sight.items.size
        count = rows.try(&.noun) || (tasks ? (n == 1 ? "1 task" : "#{n} tasks") : "#{n} rows")
        lines << {0, "line #{sight.step.line}   #{sight.step.signature.label}\t#{count}", :bold}
        sight.items.each do |item|
          lines << {1, tasks ? item.label : "row #{item.index}   #{set_label(item.label, rows)}", :ink}
          recipe_change_texts(item.changes).each { |text| lines << {2, text, :ink} }
          filled_lines(item, rows).each { |text| lines << {2, text, :hint} }
        end
        if (at = sight.failed_item) && (reason = sight.reason)
          label = rows.try(&.items[at - 1]?).try(&.key) || ""
          lines << {1, "row #{at}   #{set_label(label, rows)}", :fail}
          lines << {2, set_reason(reason), :fail}
        end
      end

      # The lines of a note a row makes that a field other than its label
      # filled, at most two: "Due: 2026-12-01".
      private def filled_lines(item : Burl::Recipe::Run::Item, rows : BurlRecipe::Rows?) : Array(String)
        row = rows.try(&.items[item.index - 1]?) || return [] of String
        values = row.cells.values[1..].reject(&.blank?)
        return [] of String if values.empty?
        body = item.changes.find(&.field.== "created").try(&.after) || return [] of String
        filled = body.split('\n').select { |text| values.any? { |v| text.includes?(v) || text.includes?(recipe_run_filled(v)) } }
        filled.first(2)
      end

      # A cell as the run fills it: `{today}` and the other date words.
      private def recipe_run_filled(cell : String) : String
        day = recipe_run_day
        cell.gsub("{today}", day.to_s("%Y-%m-%d"))
          .gsub("{yesterday}", (day - 1.day).to_s("%Y-%m-%d"))
          .gsub("{tomorrow}", (day + 1.day).to_s("%Y-%m-%d"))
      end

      # --- step-through -------------------------------------------------------

      # The right column's lines for a set step, from CHANGES
      # down, and ROWS FOR LINE n above it when the run is paused before
      # the step; nil when neither the step paused before nor the focused
      # one is a set step.
      private def recipe_set_detail_lines(state : RecipeRunState, run : Burl::Recipe::Run,
                                          focus : Burl::Recipe::Run::Record?,
                                          upcoming : Burl::Recipe::Run::Record?) : Array({String, Symbol})?
        return nil if state.undone
        if tasks = recipe_task_detail_lines(run, focus)
          return tasks unless upcoming && set_step?(upcoming.step)
        end
        if upcoming && set_step?(upcoming.step) && !(focus && focus.outcome.failed?)
          return set_before_lines(state, run, upcoming)
        end
        return nil unless focus
        if set_step?(focus.step)
          # One that only read its rows changed none (READSTEP).
          return focus.step.only_reads? ? nil : set_after_lines(run, focus)
        end
        note_row_lines(focus)
      end

      # After burl's own Add rows from notes ran: each note it was given, and
      # what happened to it, as a list of tasks is shown (`task_change_words`).
      # Nil for any other step, and after a failure, which the panel says.
      private def note_row_lines(focus : Burl::Recipe::Run::Record) : Array({String, Symbol})?
        return nil unless focus.step.verb_note.in?(BurlRecipe::Stdlib::ADDS_ROWS)
        return nil if focus.outcome.failed? || focus.outcome.pending? || focus.items.empty?
        lines = [{SET_HEADING, :hint}] of {String, Symbol}
        focus.items.each do |item|
          lines << {item.label, :bold}
          lines << {"#{SET_INDENT}#{task_change_words(focus, item)}", :ok}
        end
        lines
      end

      # Paused before a set step: what it is given, and what it would make
      # under each row (frames rl4-02, rl4-03).
      private def set_before_lines(state : RecipeRunState, run : Burl::Recipe::Run,
                                   record : Burl::Recipe::Run::Record) : Array({String, Symbol})
        given = [] of {String, Symbol}
        step = record.step
        rows = step_rows(step)
        given << {App.set_given_text(step.line, rows.try(&.item_word) || "row"), :hint}
        word, name = set_words(step)
        if rows
          if state.rows_open
            given << {"#{word}\t#{name}\t#{rows.noun}\t\thide", :cells_link}
            given << {"\t#\t#{rows.columns.join('\t')}\t", :cells_hint}
            rows.items.each_with_index do |row, k|
              cells = row.cells.values.map { |cell| recipe_run_filled(cell) }
              from = row.cells.values.find(&.includes?('{')).try { |cell| "from #{cell}" } || ""
              given << {"\t#{k + 1}\t#{cells.join('\t')}\t#{from}", :cells}
            end
          else
            labels = rows.labels(SET_LABELS).map { |l| set_label(l, rows) }.join(", ")
            labels += ", ..." if rows.count > SET_LABELS
            given << {"#{word}\t#{name}\t#{rows.noun}:  #{labels}\t\tshow all", :cells_link}
          end
        end
        given << {"", :ink}
        given << {SET_HEADING, :hint}
        sight = state.set_sight
        unless sight && sight[0] == step.line
          sight = {step.line, run.preview_step(step)}
          state.set_sight = sight
        end
        set_item_lines(sight[1].items, rows, :ok, "+ ").each { |l| given << l }
        if (at = sight[1].failed_item) && (reason = sight[1].reason)
          label = rows.try(&.items[at - 1]?).try(&.key) || ""
          given << {"row #{at}   #{set_label(label, rows)}", :fail_bold}
          given << {"    #{set_reason(reason)}", :fail}
        end
        if step.signature.burl_own? && !sight[1].failed_item
          given << {"", :ink}
          given << {App.own_list_text(sight[1].items.size, recipe_offers_step?), :hint}
        end
        given
      end

      # Under burl's own list step's CHANGES, paused before it: it is a list
      # call, which writes all of its rows or none (Paul, REVIEW 2727, (a);
      # frame rl8-4b-rl4-a). `offers` while the two buttons are there.
      def self.own_list_text(count : Int32, offers : Bool) : String
        rows = case count
               when 1 then "its row"
               when 2 then "both rows"
               else        "all #{count} rows"
               end
        writes = "It writes #{rows} or none."
        return writes unless offers
        "#{writes} step runs it and pauses after it; " \
        "step into shows burl's clauses and each row first, read-only."
      end

      # After a set step ran or failed (frame rl4-04).
      private def set_after_lines(run : Burl::Recipe::Run, focus : Burl::Recipe::Run::Record) : Array({String, Symbol})
        given = [] of {String, Symbol}
        rows = step_rows(focus.step)
        line = focus.step.line
        if (at = focus.failed_item) && (reason = focus.reason)
          given << {SET_HEADING, :hint}
          given << {App.set_failed_text(line, at, set_reason(reason)), :fail}
          given << {App.step_unwritten_text(line), :ink}
          given << {"", :ink}
          focus.items.each do |item|
            given << {"row #{item.index}   #{set_label(item.label, rows)}", :hint_bold}
            recipe_change_texts(item.changes).each do |text|
              given << {"    #{text.sub("would ", "")}\t   #{SET_NOT_KEPT}", :hint}
            end
          end
          label = rows.try(&.items[at - 1]?).try(&.key) || ""
          given << {"row #{at}   #{set_label(label, rows)}", :fail_bold}
          given << {"    #{set_reason(reason)}", :fail}
          given << {"", :ink}
          if run.wrote?
            # Steps before it stay written, as after any failed step.
            given << {"#{recipe_written_lines(run).capitalize} and stay written.", :ink}
            given << {"Undo this run takes it all back, as one undo.", :ink}
          else
            given << {SET_NOTHING_RUN, :ink}
          end
          return given
        end
        given << {SET_HEADING, :hint}
        set_item_lines(focus.items, rows, :ok, "+ ").each { |l| given << l }
        given << {focus.reason || "nothing to do: it was already done", :ok} if focus.changes.empty?
        given
      end

      # Each item as a bold row line, with its changes under it.
      private def set_item_lines(items : Array(Burl::Recipe::Run::Item), rows : BurlRecipe::Rows?,
                                 ink : Symbol, mark : String) : Array({String, Symbol})
        given = [] of {String, Symbol}
        items.each do |item|
          given << {"row #{item.index}   #{set_label(item.label, rows)}", :bold}
          recipe_change_texts(item.changes).each { |text| given << {"    #{mark}#{text.sub("would ", "")}", ink} }
        end
        given
      end

      # The word before a set step's set slot in its pattern, and the slot's
      # name: "with", "rows".
      private def set_words(step : Burl::Recipe::Run::Step) : {String, String}
        elements = step.signature.elements
        at = elements.index { |e| e.is_a?(BurlRecipe::Slot) && e.kind.set? } || return {"", ""}
        word = at > 0 ? elements[at - 1].as?(String) || "" : ""
        {word, elements[at].as(BurlRecipe::Slot).name}
      end

      # The note line of the row a failed set step failed at, for the
      # gutter mark (frame rl4-04); nil when the step's rows are not a
      # table under it.
      private def recipe_failed_row_line(run : Burl::Recipe::Run) : Int32?
        record = run.records.find { |r| r.outcome.failed? && r.failed_item } || return nil
        at = record.failed_item || return nil
        lines = @body_editor.text.split('\n')
        table = (record.step.line...lines.size).select { |i| lines[i].strip.starts_with?('|') }
        first = table.first? || return nil
        # The header row, then the rows, one per line, with nothing between.
        rows = table.take_while { |i| i - first == table.index(i) }
        row = rows[at]? || return nil
        row + 1
      end

      # --- drawing -------------------------------------------------------------

      # The x of each column of the `:cells` lines in `lines`, from `x`.
      private def set_columns(lines : Array({String, Symbol}), x : Int32) : Array(Int32)
        widths = [] of Int32
        lines.each do |text, ink|
          next unless ink.in?(:cells, :cells_hint, :cells_link)
          cells = text.split('\t')
          # The link sits at the line's end, not in a column.
          cells = cells[0...-1] if ink == :cells_link
          cells.each_with_index do |cell, k|
            w = cell.empty? ? 0 : measure_text(cell, MENU_FONT_SIZE) + 16
            (k + 1 - widths.size).times { widths << 0 }
            widths[k] = w if w > widths[k] && !(ink == :cells_link && k == cells.size - 1)
          end
        end
        at = x
        widths.map { |w| at.tap { at += w } }
      end

      # One detail line with a set's inks; false for a line it does not
      # draw. A `:cells_link` line's last cell is the link: it is drawn at
      # the column's end, and `@set_link_rect` records it for a click.
      private def draw_set_detail_line(text : String, ink : Symbol, x : Int32, y : Int32,
                                       columns : Array(Int32), right : Int32) : Bool
        case ink
        when :cells, :cells_hint, :cells_link
          cells = text.split('\t')
          link = ink == :cells_link ? cells.pop : nil
          color = recipe_ink(ink == :cells_hint ? :hint : :ink)
          cells.each_with_index do |cell, k|
            next if cell.empty?
            hint = ink == :cells && k == cells.size - 1 && cell.starts_with?("from ")
            draw_text(cell, columns[k]? || x, y, MENU_FONT_SIZE, hint ? recipe_ink(:hint) : color)
          end
          if link
            w = measure_text(link, MENU_FONT_SIZE)
            lx = right - w
            draw_text(link, lx, y, MENU_FONT_SIZE, Palette.link)
            Raylib.draw_rectangle(lx, y + MENU_FONT_SIZE + 1, w, 1, Palette.link)
            @set_link_rect = {lx, y, w, RUN_DOC_ROW}
          end
          true
        when :bold, :hint_bold, :fail_bold
          base = ink == :bold ? :ink : (ink == :hint_bold ? :hint : :fail)
          draw_text(text, x, y, MENU_FONT_SIZE, recipe_ink(base), Fonts::Face::Bold)
          true
        else
          # A row's change sits under the row, indented (rl4-02): the
          # wrap drops leading spaces, so the indent is drawn here.
          indent = text.starts_with?(SET_INDENT) ? 18 : 0
          return false unless indent > 0 || text.includes?('\t')
          head, _, tail = text.lstrip.partition('\t')
          draw_text(head, x + indent, y, MENU_FONT_SIZE, recipe_ink(ink))
          unless tail.empty?
            draw_text(tail, x + indent + measure_text(head, MENU_FONT_SIZE), y, MENU_FONT_SIZE, recipe_ink(:hint))
          end
          true
        end
      end

      # Where show all or hide was drawn this frame, for a click. Written
      # only in this file; the panel empties it each frame through
      # `#forget_set_link!`.
      @set_link_rect : {Int32, Int32, Int32, Int32}? = nil

      private def forget_set_link! : Nil
        @set_link_rect = nil
      end

      # A click on show all or hide opens or folds the rows (frame rl4-03).
      private def recipe_set_link_clicked!(px : Int32, py : Int32) : Bool
        x, y, w, h = @set_link_rect || return false
        return false unless px >= x && px < x + w && py >= y && py < y + h
        recipe_rows_toggle!
        true
      end

      # Opens a set step's rows, or folds them back.
      def recipe_rows_toggle! : Nil
        state = recipe_run_state || return
        state.rows_open = !state.rows_open
      end

      # What a reading step gives, `value`, in its preview and in
      # step-through once it ran: "gives 3 tasks: Buy stamps +home, Call
      # plumber +home, Read a book +fun", "gives 0 files", or a row's first
      # cell. A call to a verb whose steps only read hands back no value, so
      # it "only reads" (REVIEW 2848; frame readstep-02). Nil for a step that
      # may write, which says its changes.
      private def recipe_gives_text(step : Burl::Recipe::Run::Step, value : Burl::Recipe::Run::Value?,
                                    passed : Burl::Recipe::Run::Passed? = nil) : String?
        return nil unless step.only_reads?
        case value
        when BurlRecipe::SetValue
          # Notes a list held that the step passed over are counted, so none
          # is left out in silence.
          from = passed.try { |skip| " from #{skip.notes} notes" }
          over = passed.try { |skip| "; #{skip.over} cannot hold #{skip.what}" }
          return "gives #{value.noun}#{from}#{over}" if value.count.zero?
          more = value.count > RECIPE_GIVES_SHOWN ? ", ..." : ""
          "gives #{value.noun}#{from}: #{value.labels(RECIPE_GIVES_SHOWN).join(", ")}#{more}#{over}"
        when BurlRecipe::Row  then "gives a row: #{value.key}"
        when BurlRecipe::Task then "gives a task: #{value.text}"
        when String           then "gives #{value}"
        else                       "only reads"
        end
      end

      # How many of a reading step's items its preview names.
      RECIPE_GIVES_SHOWN = 3
    end
  end
end
