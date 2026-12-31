require "./app"

module Burl
  module UI
    # The RUN panel's two bodies: a preview's step list (run-preview,
    # run-again), and a run's steps beside the bindings after the last
    # step and that step's change (run-step-*-ruled, run-stopped,
    # run-failed). Text is the chrome font, as the frames draw it.
    class App
      # A preview's lines, each `{indent, text, ink}`, a link as it reads.
      def recipe_preview_lines(state : RecipeRunState) : Array({Int32, String, Symbol})
        @panel_titles.clear
        recipe_sight_rows(state).map { |indent, text, ink| {indent, Burl::WikiLinks.as_read(text), ink} }
      end

      private def recipe_sight_rows(state : RecipeRunState) : Array({Int32, String, Symbol})
        lines = [] of {Int32, String, Symbol}
        day = recipe_run_day
        # tomorrow only when a step uses it (REVIEW 2786 Q3; frame rl6-match-01).
        tomorrow = recipe_uses_tomorrow? ? ", tomorrow = #{(day + 1.day).to_s("%Y-%m-%d")}" : ""
        lines << {0, "As if run now, #{state.started}. today = #{day.to_s("%Y-%m-%d")}, " \
                     "yesterday = #{(day - 1.day).to_s("%Y-%m-%d")}#{tomorrow}.", :hint}
        return lines if recipe_preview_conditions(state, lines)
        if counting = state.counting
          recipe_counting_lines(counting, lines)
          return lines
        end
        all_done = true
        schedules = recipe_schedule_lines
        state.foresight.each do |sight|
          # A schedule above this step, as run-preview lists it: a run
          # started here does not wait for it.
          while (s = schedules.first?) && s[0] < sight.step.line
            schedules.shift
            lines << {0, "line #{s[0]}   #{s[1]}", :bold}
            lines << {1, "a schedule: a run you start here does not wait for it", :hint}
          end
          # burl's own list steps keep rl4's and rl5's preview (REVIEW 2727, (a)).
          if sight.list_call && !sight.step.signature.burl_own?
            recipe_list_sight_lines(sight, state, lines)
            all_done = false
          elsif !sight.items.empty? || sight.failed_item
            recipe_set_sight_lines(sight, lines)
            all_done = false
          else
            all_done = false unless recipe_sight_lines(sight, lines)
          end
        end
        # Said once, however many steps cannot predict the same thing
        # (RL4: two template steps said it twice, frame rl4-05).
        unpredicted = state.foresight.flat_map(&.unpredicted).uniq!
        if all_done
          lines << {0, "Running it would change nothing.", :hint}
        else
          lines << {0, unpredicted.empty? ? "Not predicted: nothing. Every step's preview is complete." : "Not predicted: #{unpredicted.join("; ")}.", :hint}
        end
        lines
      end

      # Whether the open recipe writes tomorrow, as `{tomorrow}` or after a
      # due key in a matching query, so the preview's first line names it.
      private def recipe_uses_tomorrow? : Bool
        @body_editor.text.matches?(/\{tomorrow\}|(?:due|due_before|due_after):tomorrow\b/)
      end

      # One step's preview lines, onto `lines`: its line and label, then
      # why it cannot be told, or each change it would make. True when the
      # step has nothing to do.
      private def recipe_sight_lines(sight : Burl::Recipe::Run::Foresight,
                                     lines : Array({Int32, String, Symbol})) : Bool
        lines << {0, "line #{sight.step.line}   #{sight.step.signature.label}", :bold}
        # A matching query that held a date word, as it runs (frame rl6-match-01).
        sight.query.try { |query| lines << {1, %(matching "#{query}"), :hint} }
        if adds = sight.adds
          # The text is known though its note is not made yet (REVIEW 2859,
          # frame textblock-04).
          many = adds.added.size
          into = adds.title.try { |title| "#{title}, which line #{adds.made_on} makes" } || "the note line #{adds.made_on} makes"
          lines << {1, "would add #{many} #{many == 1 ? "line" : "lines"} to #{into}:", :ink}
          adds.added.each { |text| lines << {2, text.gsub('\t', "  "), :ok} }
          false
        elsif reason = sight.reason
          lines << {1, reason, reason.starts_with?("would fail") ? :fail : :hint}
          # A step that would only skip changes nothing.
          sight.skipped
        elsif gives = recipe_gives_text(sight.step, sight.bound, sight.passed)
          # A reading step writes nothing and says what it gives (RL8 5c, W3).
          lines << {1, gives, :hint}
          true
        elsif sight.changes.empty?
          lines << {1, "nothing to do: it is already done", :ok}
          true
        else
          # burl's own step reads as the one step it was (RL8 unit 4b2).
          summed = BurlRecipe::Stdlib.own_step?(sight.step.verb_note)
          recipe_change_texts(sight.changes, summed).each { |text| lines << {1, text, :ink} }
          false
        end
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

      # The open recipe's `Schedule:` lines, `{note line, text}`.
      private def recipe_schedule_lines : Array({Int32, String})
        @body_editor.text.split('\n').each_with_index.compact_map do |text, i|
          Burl::Recipe::Schedule.line_text?(text).try { |line| {i + 1, line} }
        end.to_a
      end

      # The STEPS column, the panel's right column and a preview's lines as
      # this frame drew them, for the manifest, on `@drawn_run_bar`'s terms
      # (app_recipe_run_draw.cr): their lines name notes by title, a read
      # the manifest must not make after the database has closed (plan 430's
      # audit; recipe-away-steps, recipe-away-preview). Written only in this
      # file, and emptied by `#draw_recipe_run` each frame through
      # `#forget_drawn_run_panel!`.
      @drawn_run_detail = [] of String
      @drawn_run_preview = [] of String
      @drawn_run_steps = [] of String

      private def forget_drawn_run_panel! : Nil
        @drawn_run_detail = [] of String
        @drawn_run_preview = [] of String
        @drawn_run_steps = [] of String
        forget_set_link!
        forget_binding_links!
      end

      # What a panel drawn in another file (the verb note's preview) says it
      # drew, so this file stays the one that writes the ivar.
      private def note_drawn_run_preview!(lines : Array(String)) : Nil
        @drawn_run_preview = lines
      end

      # The same for a right column drawn in another file (the examples').
      private def note_drawn_run_detail!(lines : Array(String)) : Nil
        @drawn_run_detail = lines
      end

      private def draw_recipe_preview(state : RecipeRunState, top : Int32) : Nil
        lines = recipe_preview_lines(state)
        # A list call's links carry their call's line after a 0x1F, which
        # the manifest leaves out (RL8).
        @drawn_run_preview = lines.map(&.[1].sub(/\x1F\d+/, "").gsub('\t', "   "))
        forget_list_links!
        draw_recipe_lines(lines, @body_pane_x + RUN_PAD, top)
      end

      # Preview lines from `y` down, wrapped to the pane, until the panel
      # ends.
      private def draw_recipe_lines(lines : Array({Int32, String, Symbol}), x : Int32, y : Int32) : Nil
        lines.each do |indent, text, ink|
          if draw_recipe_list_line(text, ink, x, y)
            y += RUN_DOC_ROW
            break if y > content_h - RUN_DOC_ROW
            next
          end
          room = @body_pane_x + @body_pane_width - RUN_PAD - (x + indent * 36)
          if text.includes?('\t')
            # A head in its ink and a hint after it, on one row (rl4-05).
            head, tail = text.split('\t', 2)
            face = ink == :bold ? Fonts::Face::Bold : Fonts::Face::Regular
            draw_text(head, x + indent * 36, y, MENU_FONT_SIZE, recipe_ink(ink), face)
            draw_text(tail, x + indent * 36 + measure_text(head, MENU_FONT_SIZE) + 24, y, MENU_FONT_SIZE, recipe_ink(:hint))
            y += RUN_DOC_ROW
            next
          end
          recipe_run_wrap(text, room).each do |piece|
            draw_text(piece, x + indent * 36, y, MENU_FONT_SIZE, recipe_ink(ink),
              ink == :bold ? Fonts::Face::Bold : Fonts::Face::Regular)
            y += RUN_DOC_ROW
          end
          break if y > content_h - RUN_DOC_ROW
        end
      end

      private def recipe_ink(ink : Symbol) : Raylib::Color
        case ink
        when :ok   then RUN_OK
        when :fail then LINT_INK
        when :next then RUN_NEXT
        when :hint then link_picker_detail_color
        else            Chrome.ink
        end
      end

      # The STEPS column, each `{text, ink}`.
      #
      # A call to a verb note not yet run says what it is under its line
      # ("a verb note, 2 steps", vn-step-at-verb). One being stepped
      # through is marked ".." and its own steps are listed under it as
      # "its line N", indented a level per call (vn-step-into).
      def recipe_step_lines(run : Burl::Recipe::Run) : Array({String, Symbol})
        @panel_titles.clear
        recipe_work_of(run).try { |work| return recipe_counted_steps(work) }
        upcoming = run.status.paused? && !run.at_gate? ? run.frames.last.next_record : nil
        entered = run.frames.compact_map(&.call)
        lines = recipe_condition_rows(run)
        run.records.each { |record| recipe_step_line(record, upcoming, entered, 0, lines) }
        lines
      end

      private def recipe_step_line(record : Burl::Recipe::Run::Record, upcoming : Burl::Recipe::Run::Record?,
                                   entered : Array(Burl::Recipe::Run::Record), depth : Int32,
                                   lines : Array({String, Symbol})) : Nil
        pad = "    " * depth
        # A list call names its count once it has run (frame rl8-14), when
        # step into shows it (rl8-10) and after an undo (rl8-16); not while
        # it waits (rl8-09), and not when it failed (rl8-15).
        undone = recipe_run_state.try(&.undone) || false
        looking = recipe_run_state.try(&.run).try(&.looking).try(&.same?(record)) || false
        hidden = (record.outcome.pending? && !undone && !looking) || record.outcome.failed?
        # burl's own list steps keep rl4's and rl5's rows (REVIEW 2727, (a)): they
        # name a count only while step into shows them (frame rl8-17).
        hidden ||= record.step.signature.burl_own? && !looking
        ran = hidden ? nil : recipe_list_ran(record)
        head = "#{depth.zero? ? "line" : "its line"} #{record.step.line}  #{ran || record.step.signature.label}"
        if looking
          lines << {"#{pad}..  #{head}", :next}
          lines.concat(recipe_looking_step_lines(record, pad))
          return
        end
        if entered.any?(&.same?(record))
          lines << {"#{pad}..  #{head}", :next}
          record.children.each { |child| recipe_step_line(child, upcoming, entered, depth + 1, lines) }
          return
        end
        case record.outcome
        in .read?         then lines << {"#{pad}ok  #{head}  #{recipe_read_count(record)}", :ok}
        in .written?      then lines << {"#{pad}ok  #{head}  #{(ran ? nil : recipe_task_count(record)) || "written"}", :ok}
        in .already_done? then lines << {"#{pad}ok  #{head}  #{(ran ? nil : recipe_task_count(record)) || (record.step.only_reads? ? "read" : "already done")}", :ok}
        in .skipped?      then lines << {"#{pad}--  #{head}  #{record.reason}", :hint}
        in .failed?       then lines << {"#{pad}X  #{head}  #{recipe_list_failed_text(record) || "failed"}", :fail}
        in .not_kept?     then lines << {"#{pad}    #{head}  not kept", :hint}
        in .pending?
          if recipe_starting_at?(record)
            lines << {"#{pad}>  #{head}  running", :next}
          elsif record.same?(upcoming)
            lines << {"#{pad}>  #{head}", :next}
            recipe_run_state.try(&.stopped_by).try { |said| lines << {"#{pad}      #{said}", :fail} }
            if record.call? && !record.step.signature.burl_own?
              clauses = (recipe_unrolled(record) || record.step.list) && recipe_clause_count(record.step)
              shape = clauses ? "#{clauses} clauses" : recipe_steps_word(record.children.size)
              lines << {"#{pad}      #{recipe_call_kind(record.step)}, #{shape}", :hint}
            end
          else
            lines << {"#{pad}    #{head}  not run", :hint}
          end
        end
        # A list call that went through a different number than the preview
        # counted says so under its row (frame rl8-14).
        if ran && (changed = recipe_count_changed(record))
          lines << {"#{pad}    #{changed}", :hint}
        end
      end

      # What a step that read tasks found: "3 tasks" (REVIEW 2150 item 4,
      # frame rl5-01 v2).
      private def recipe_read_count(record : Burl::Recipe::Run::Record) : String
        name = record.step.bind
        case value = name.try { |n| record.bindings[n]? }
        when BurlRecipe::SetValue then value.noun
        else                           "read"
        end
      end

      private def recipe_steps_word(count : Int32) : String
        count == 1 ? "1 step" : "#{count} steps"
      end

      # What a call runs, under its line in STEPS: a verb note, or a verb
      # written in this same note, with its line (Paul, REVIEW 2114 item 3,
      # frame rl2-04).
      private def recipe_call_kind(step : Burl::Recipe::Run::Step) : String
        (line = step.local_line) ? "this note's verb, line #{line}" : "a verb note"
      end

      # What a call calls, in NEXT's sentence.
      private def recipe_callee(step : Burl::Recipe::Run::Step) : String
        return "the verb note #{step.verb_title}" unless line = step.local_line
        "this note's own #{step.verb_title} (line #{line})"
      end

      # The step the right column is about: the failed one, else the last
      # that ran in the frame being stepped through. Nil inside a verb note
      # none of whose steps has run yet, and before the first step.
      private def recipe_focus(run : Burl::Recipe::Run) : Burl::Recipe::Run::Record?
        records = run.frames.last.records
        run.records.find(&.outcome.failed?) || records.reverse.find { |r| !r.outcome.pending? }
      end

      # The right column: the bindings after the focused step, and its
      # change, or the reason it failed, or the stop. Paused before a call
      # to a verb note, what step and step into would do instead of a
      # change (vn-step-at-verb); inside one, which verb and where it was
      # called from, first (vn-step-into).
      # A link stands as it reads.
      def recipe_detail_lines(state : RecipeRunState, run : Burl::Recipe::Run) : Array({String, Symbol})
        @panel_titles.clear
        recipe_work_of(run).try { |work| return work.detail }
        recipe_detail_rows(state, run).map { |text, ink| {Burl::WikiLinks.as_read(text), ink} }
      end

      private def recipe_detail_rows(state : RecipeRunState, run : Burl::Recipe::Run) : Array({String, Symbol})
        lines = [] of {String, Symbol}
        focus = recipe_focus(run)
        call = run.frames.last.call
        conditions = recipe_condition_details(run)
        return conditions if run.status.skipped?
        if (looking = run.looking) && run.status.paused?
          return recipe_looking_detail_lines(looking)
        end
        if run.at_gate?
          lines << {"BINDINGS before line #{run.records.first?.try(&.step.line)}", :hint}
          recipe_binding_lines(run.bindings, :ink, run.kinds).each { |l| lines << l }
          lines << {"", :ink}
          return lines + conditions
        end
        unless conditions.empty?
          lines.concat(conditions)
          lines << {"", :ink}
        end
        upcoming = run.status.paused? ? run.frames.last.next_record : nil
        if call && run.status.paused?
          lines << {"INSIDE  #{call.step.verb_title}, called from line #{call.step.line}", :next}
          if upcoming && (quoted = recipe_verb_line(call, upcoming))
            lines << {"its line #{upcoming.step.line}: #{quoted}", :hint}
          end
          lines << {"", :ink}
        end
        bindings = focus.try(&.bindings) || run.bindings
        kinds = focus.try(&.kinds) || run.kinds
        heading = if call && run.status.paused?
                    focus ? "BINDINGS in #{call.step.verb_title}, after its line #{focus.step.line}" : "BINDINGS in #{call.step.verb_title}"
                  else
                    focus ? "BINDINGS after line #{focus.step.line}" : "BINDINGS"
                  end
        lines << {heading, :hint}
        recipe_binding_lines(bindings, :ink, kinds).each { |l| lines << l }
        lines << {"", :ink}
        # burl's own Make note with rows keeps rl4's ROWS and CHANGES before it.
        if upcoming && upcoming.call? && !(upcoming.step.signature.burl_own? && set_step?(upcoming.step))
          (recipe_next_list_lines(run, upcoming) || recipe_next_call_lines(run, upcoming)).each { |l| lines << l }
          return lines
        end
        if !state.undone && focus && (list = recipe_list_detail_lines(state, run, focus))
          lines.concat(list)
          return lines
        end
        if set = recipe_set_detail_lines(state, run, focus, upcoming)
          set.each { |l| lines << l }
          return lines
        end
        lines << {"THIS STEP'S CHANGE", :hint}
        recipe_change_lines(state, run, focus).each { |l| lines << l }
        lines
      end

      # `kinds` is each name's declared kind (`Record#kinds`): a text value
      # is shown with the kind its slot declares, so a `{day: date}` reads
      # "date" and a `{shot: attachment}` "attachment" (plan 430 backlog
      # (v)). A name with none is a date word or text, as before.
      private def recipe_binding_lines(bindings : Hash(String, Burl::Recipe::Run::Value), ink : Symbol,
                                       kinds : Hash(String, BurlRecipe::Kind)? = nil) : Array({String, Symbol})
        lines = [] of {String, Symbol}
        bindings.each do |name, value|
          shown = case value
                  in Int64 then "note   [[#{recipe_bound_title(value)}]]"
                    # An attachment says the note it is on (Paul, REVIEW 2139).
                  in Burl::Recipe::Run::Attached then "attachment   #{value.filename} on #{recipe_bound_title(value.note)}"
                  in String                      then "#{recipe_text_kind(name, kinds)}   #{value}"
                  in BurlRecipe::Task            then "task   #{value.text}"
                  in BurlRecipe::Tasks           then "tasks   #{value.noun}"
                  in BurlRecipe::Row             then "row   #{value.key}"
                  in BurlRecipe::Rows            then "rows   #{value.noun}"
                  in BurlRecipe::Attachments     then "attachments   #{value.noun}"
                  in BurlRecipe::Notes           then "notes   #{value.noun}"
                  in BurlRecipe::HeadingItem     then "heading   #{value.words}"
                  in BurlRecipe::LineItem        then "line   #{value.text}"
                  in BurlRecipe::CodeItem        then "code   #{value.text.each_line.first? || value.language}"
                  in BurlRecipe::Headings        then "headings   #{value.noun}"
                  in BurlRecipe::Lines           then "lines   #{value.noun}"
                  in BurlRecipe::Codes           then "code blocks   #{value.noun}"
                  end
          # A set shows its first items under it, and show opens them all,
          # one a line (plan 430 RL5, frame rl5-01 v2).
          unless value.is_a?(BurlRecipe::SetValue)
            lines << {"#{name.ljust(14)}#{shown}", ink}
            next
          end
          if value.count.zero?
            lines << {"#{name.ljust(14)}#{shown}", ink}
            next
          end
          open = recipe_run_state.try(&.sets_open.includes?(name)) || false
          lines << {"#{name.ljust(14)}#{shown}\t#{open ? "hide" : "show"}", :set_binding}
          if open
            value.item_labels.first(recipe_panel_rows).each { |label| lines << {"#{App::SET_INDENT}#{recipe_set_first([label], 1)}", :hint} }
          else
            lines << {"#{App::SET_INDENT}#{recipe_set_first(value.labels(App::SET_LABELS), value.count)}", :hint}
          end
        end
        lines
      end

      # The title of a note a name holds, also once the run's undo took it away.
      private def recipe_bound_title(id : Int64) : String
        recipe_run_state.try { |state| state.gone[id]? if state.undone } || recipe_note_title(id)
      end

      # The kind a text value is shown with: the one declared for `name`,
      # else a date word's "date", else "text".
      private def recipe_text_kind(name : String, kinds : Hash(String, BurlRecipe::Kind)?) : String
        if kind = kinds.try(&.[name]?)
          return kind.to_s.downcase
        end
        name.in?("today", "yesterday", "tomorrow") ? "date" : "text"
      end

      # A set's first labels as fit the detail column, with ", ..." when
      # some are left out, and a label too long for the column cut short
      # with "..." (REVIEW 2150 Q2: "cut short with ... at the panel's
      # edge").
      private def recipe_set_first(labels : Array(String), count : Int32) : String
        room = @body_pane_width - @body_pane_width * 43 // 100 - RUN_PAD - 18
        App.first_labels(labels, count, room) { |text| measure_text(text, MENU_FONT_SIZE) }
      end

      # `#recipe_set_first` for a column `room` wide, where the block gives a
      # text's width.
      def self.first_labels(labels : Array(String), count : Int32, room : Int32, & : String -> Int32) : String
        shown = ""
        # Before a label is cut, or a part of an id could be left.
        labels.map { |label| Burl::WikiLinks.as_read(label) }.each_with_index do |label, k|
          trial = shown.empty? ? label : "#{shown}, #{label}"
          rest = k + 1 < count ? ", ..." : ""
          if yield(trial + rest) <= room
            shown = trial
            next
          end
          return "#{shown}, ..." unless shown.empty?
          cut = label
          while cut.size > 1 && yield("#{cut}...") > room
            cut = cut[0...-1]
          end
          return "#{cut}..."
        end
        count > labels.size ? "#{shown}, ..." : shown
      end

      # NEXT, paused before `call`: the verb note it calls with the values
      # it gives, then what each button would do (vn-step-at-verb).
      private def recipe_next_call_lines(run : Burl::Recipe::Run, call : Burl::Recipe::Run::Record) : Array({String, Symbol})
        values = call.step.slots.map { |slot, token| "#{slot.name} = #{token.text}" }.join(", ")
        given = values.empty? ? "" : " with #{values}"
        # burl's own step that is no list is shown, not entered (W1, RL8
        # unit 4b2).
        if BurlRecipe::Stdlib.own_step?(call.step.verb_note)
          return [{"NEXT", :hint},
                  {"line #{call.step.line} calls #{call.step.verb_title}#{given}.", :ink},
                  {"step runs it; step into shows burl's steps for it, read-only.", :hint}]
        end
        sibling = run.frames.last.records.skip_while { |r| !r.same?(call) }[1]?
        pause = sibling ? "pauses at #{run.frames.size > 1 ? "its " : ""}line #{sibling.step.line}" : "pauses after it"
        lines = [recipe_next_heading,
                 {"line #{call.step.line} calls #{recipe_callee(call.step)}#{given}.", :ink}]
        return lines unless recipe_offers_step?
        lines << {"step runs all of it and #{pause}.", :hint}
        lines << {"step into pauses before its first line, with step out to finish it.", :hint}
      end

      # The text of the verb note's line `record` runs, as written there,
      # for the INSIDE heading; nil when it cannot be read.
      private def recipe_verb_line(call : Burl::Recipe::Run::Record, record : Burl::Recipe::Run::Record) : String?
        id = call.step.verb_note || return nil
        body = @notes.find(id).try(&.body) || return nil
        body.split('\n')[record.step.line - 1]?.try(&.strip)
      end

      # After a call to a verb note ran whole: the bindings its own steps
      # left, the date words aside, which every frame has. They ended when
      # it returned, so they are shown once, dimmed (vn-step-folded). Nil
      # for a step that called no verb note, or one whose steps bound none.
      private def recipe_returned_bindings(record : Burl::Recipe::Run::Record) : Hash(String, Burl::Recipe::Run::Value)?
        return nil unless record.call?
        last = record.children.reverse.find { |r| !r.outcome.pending? } || return nil
        own = last.bindings.reject { |name, _| name.in?("today", "yesterday", "tomorrow") }
        own.empty? ? nil : own
      end

      private def recipe_change_lines(state : RecipeRunState, run : Burl::Recipe::Run,
                                      focus : Burl::Recipe::Run::Record?) : Array({String, Symbol})
        out = [] of {String, Symbol}
        return [{"This run was undone: everything it wrote was taken back#{recipe_undone_lists(run)}.", :ink}] if state.undone
        if focus && focus.outcome.skipped?
          out << {"line #{focus.step.line} #{focus.reason}", :ink}
        elsif focus && (reason = focus.reason)
          out << {"line #{focus.step.line} failed: #{reason}", :fail}
        elsif run.status.stopped? && (index = run.next_index)
          out << {"You stopped the run before line #{run.records[index].step.line}.", :ink}
        elsif focus
          # burl's own step that is no list reads as the one step it was:
          # no call, its bodies said once, no bindings of its own (RL8 unit
          # 4b2).
          step = BurlRecipe::Stdlib.own_step?(focus.step.verb_note)
          if focus.call? && !step
            ran = focus.children.count { |r| !r.outcome.pending? }
            out << {"line #{focus.step.line} called #{focus.step.verb_title}, which ran #{recipe_steps_word(ran)}:", :hint}
          end
          recipe_change_texts(focus.changes, step).each { |text| out << {"+ #{text.sub("would ", "")}", :ok} }
          if gives = recipe_gives_text(focus.step, focus.read, focus.passed)
            out << {gives, :hint}
          elsif focus.changes.empty?
            out << {"nothing to do: it was already done", :ok}
          end
          (step ? nil : recipe_returned_bindings(focus)).try do |own|
            out << {"", :ink}
            out << {"Its own bindings, gone when it returned:", :hint}
            kinds = focus.children.reverse.find { |r| !r.outcome.pending? }.try(&.kinds)
            recipe_binding_lines(own, :hint, kinds).each { |l| out << l }
          end
        end
        if (run.status.failed? || run.status.stopped?) && run.wrote?
          out << {"", :ink}
          out << {"#{recipe_written_lines(run).capitalize} and stay written.", :ink}
          out << {"Undo this run takes it all back, as one undo.", :ink}
        end
        out
      end

      private def draw_recipe_steps(state : RecipeRunState, top : Int32) : Nil
        run = state.run || return
        x = @body_pane_x + RUN_PAD
        split = @body_pane_x + @body_pane_width * 43 // 100
        forget_list_links!
        draw_text("STEPS", x, top, MENU_FONT_SIZE, link_picker_detail_color)
        y = top + RUN_DOC_ROW
        lines = recipe_step_lines(run)
        @drawn_run_steps = lines.map(&.[0])
        lines.each do |text, ink|
          if ink == :steps_all
            indent = text.size - text.lstrip.size
            draw_recipe_list_link(text.lstrip, x + measure_text(text[0, indent], MENU_FONT_SIZE), y, :all,
              run.looking.try(&.step.line) || 0)
            y += RUN_DOC_ROW
            next
          end
          face = ink == :next ? Fonts::Face::Bold : Fonts::Face::Regular
          App.step_pieces(text, split - RUN_PAD * 2 - x) { |t| measure_text(t, MENU_FONT_SIZE) }.each do |piece, dx|
            draw_text(piece, x + dx, y, MENU_FONT_SIZE, recipe_ink(ink), face)
            y += RUN_DOC_ROW
          end
        end
        Raylib.draw_rectangle(split - RUN_PAD, top - 4, 1, content_h - top - RUN_PAD, RC_RULE)
        y = top
        detail = recipe_detail_lines(state, run)
        @drawn_run_detail = detail.map { |text, _| text.gsub('\t', "   ").strip }
        columns = set_columns(detail, split)
        right = @body_pane_x + @body_pane_width - RUN_PAD
        detail.each do |text, ink|
          room = @body_pane_x + @body_pane_width - split - RUN_PAD
          if ink == :changes_all
            draw_recipe_list_link(text, split, y, :all, recipe_focus(run).try(&.step.line) || 0)
            y += RUN_DOC_ROW
            next
          end
          if ink == :set_binding
            draw_binding_link_line(text, split, y)
            y += RUN_DOC_ROW
            next
          end
          if draw_set_detail_line(text, ink, split, y, columns, right)
            y += RUN_DOC_ROW
            next
          end
          recipe_run_wrap(text, room).each do |piece|
            draw_text(piece, split, y, MENU_FONT_SIZE, recipe_ink(ink))
            y += RUN_DOC_ROW
          end
          break if y > content_h - RUN_DOC_ROW
        end
      end

      # A STEPS line as drawn, each piece with its x from the column's left,
      # `measure` giving a text's width. A line that fits in `room` is one
      # piece at 0, drawn as it always was; a wider one wraps at spaces
      # under its own indent rather than running into the right column, as
      # burl's own Make note's clause lines would (rl8-own-step-into-rows;
      # burl-coordinator, 2026-12-20).
      def self.step_pieces(text : String, room : Int32, &measure : String -> Int32) : Array({String, Int32})
        return [{text, 0}] if measure.call(text) <= room
        body = text.lstrip
        left = measure.call(text[0, text.size - body.size])
        lines = [""]
        body.split(' ').each do |word|
          trial = lines[-1].empty? ? word : "#{lines[-1]} #{word}"
          if measure.call(trial) > room - left && !lines[-1].empty?
            lines << word
          else
            lines[-1] = trial
          end
        end
        lines.map { |line| {line, left} }
      end

      # `text` broken at spaces into lines no wider than `room`, in the
      # panel's font: a long line wraps rather than running past the panel.
      def recipe_run_wrap(text : String, room : Int32) : Array(String)
        App.wrap_words(text, room) { |line| measure_text(line, MENU_FONT_SIZE) }
      end

      # `text` broken at spaces into lines no wider than `room`, where the
      # block gives a text's width. A word wider than that stays whole.
      def self.wrap_words(text : String, room : Int32, & : String -> Int32) : Array(String)
        lines = [""]
        text.split(' ').each do |word|
          trial = lines[-1].empty? ? word : "#{lines[-1]} #{word}"
          if yield(trial) > room && !lines[-1].empty?
            lines << word
          else
            lines[-1] = trial
          end
        end
        lines
      end
    end
  end
end
