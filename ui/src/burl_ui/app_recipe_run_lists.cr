require "./app"
require "./jobs"

module Burl
  module UI
    # A list call's preview while the compile is still counting its items
    # (plan 430, RL8 unit 3b1; frame rl8-07). The compile runs off the
    # frame (`App#recipe_preview_off_frame!`) and reports each item here as
    # it counts it; the frame takes the reports at its own pace, so the
    # window keeps drawing and taking input (Product guidance, *slow is
    # fine; blocking is not*).
    #
    # `pause_at` is a script's hook (`recipe-count-pause:N`): the compile
    # waits after counting that many items, so a scenario draws the
    # counting state on the same frame every run. Nothing else sets it.
    class RecipeCounting
      record Report, line : Int32, count : Int32, label : String, word : String,
        said : Array(BurlRecipe::Run::Said)

      # How many items' changes the counting row shows (frame rl8-07).
      SHOWN = 1

      # Each list call's count so far, by its line, and its first items.
      getter counts = {} of Int32 => {Int32, Array(Report)}
      getter pause_at : Int32?
      # Sent once the compile has stopped at `pause_at`.
      getter paused = Channel(Nil).new(1)

      # The recipe's text the count is of: an edit of it stops the count.
      getter text : String

      # Raised in the compile once `#stop!` was called, so that it ends, its
      # plan is let go and its handle is closed.
      class Stopped < Exception
      end

      def initialize(@pause_at : Int32? = nil, @text : String = "")
        @reports = Channel(Report).new(4096)
        @hold = Channel(Nil).new
        @stopping = Channel(Nil).new
      end

      # Ends the compile at the item it is on. On the frame; a second call
      # does nothing.
      def stop! : Nil
        @stopping.close
      end

      def stopped? : Bool
        @stopping.closed?
      end

      # From the compile's thread, at each item: ends it once stopped.
      def check! : Nil
        raise Stopped.new if stopped?
      end

      # From the compile's thread: one more item counted. A channel nobody
      # reads is full after 4096 items, so waiting for room ends at a stop
      # too, as the pause does.
      def report(report : Report) : Nil
        select
        when @reports.send(report)
        when @stopping.receive?
          raise Stopped.new
        end
        return unless report.count == @pause_at
        @paused.send(nil)
        select
        when @hold.receive
        when @stopping.receive?
          raise Stopped.new
        end
      end

      # On the frame: takes every report that has arrived. True when one did.
      def drain : Bool
        took = false
        loop do
          select
          when report = @reports.receive
            took = true
            count, first = @counts[report.line]? || {0, [] of Report}
            first << report if first.size < SHOWN
            @counts[report.line] = {Math.max(count, report.count), first}
          else
            break
          end
        end
        took
      end
    end

    @[Part("window")]
    class App
      RECIPE_PREVIEW_JOB = "recipe-preview"

      # How many items an opened list call shows before "show all" (frame
      # rl8-06).
      LIST_SHOWN = 3

      # The count a script stops the next preview's compile at, or nil.
      @recipe_count_pause : Int32? = nil

      # The open, close and show all links drawn this frame, each with what
      # it does and its list call's line. Written only in this file.
      @list_links = [] of {Int32, Int32, Int32, Int32, Symbol, Int32}

      # Whether a plan goes through a list, at any depth: a preview then
      # compiles off the frame, since a list's length has no bound.
      private def recipe_list_plan?(steps : Array(Burl::Recipe::Run::Step)) : Bool
        steps.any? { |step| !step.list.nil? || recipe_list_plan?(step.inner) }
      end

      # Starts the preview's compile off the frame, on a read-only handle of
      # its own (ADR-0050 B), and shows the counting state until it lands.
      private def recipe_preview_off_frame!(state : RecipeRunState, plan : Array(Burl::Recipe::Run::Step), id : Int64) : Nil
        path, text, day = @db.path, @body_editor.text, recipe_run_day
        counting = recipe_count_start!(state, text)
        @jobs.submit(RECIPE_PREVIEW_JOB) do
          calls = [] of Burl::Recipe::Run::FirstCall
          sights = App.recipe_preview_job(path, plan, id, text, day, counting, calls)
          -> { recipe_preview_landed!(id, counting, sights, calls) if sights }
        end
      end

      # The same for a clause of verb note `id`, given `values`.
      private def recipe_verb_preview_off_frame!(state : RecipeRunState, id : Int64, clause : Int32,
                                                 values : Hash(String, Burl::Recipe::Run::Value)) : Nil
        path, text, day = @db.path, @body_editor.text, recipe_run_day
        counting = recipe_count_start!(state, text)
        @jobs.submit(RECIPE_PREVIEW_JOB) do
          sights = App.recipe_verb_preview_job(path, id, text, clause, values, day, counting)
          -> { recipe_preview_landed!(id, counting, sights) if sights }
        end
      end

      # A new count of `text` in `state`, which stops the one before.
      private def recipe_count_start!(state : RecipeRunState, text : String) : RecipeCounting
        counting = RecipeCounting.new(@recipe_count_pause, text)
        @recipe_count_pause = nil
        state.counting = counting
        state.foresight = [] of Burl::Recipe::Run::Foresight
        counting
      end

      # Every frame, for each preview still counting: takes its reports, so
      # one whose note is not the open one goes on, and stops the open
      # note's when the recipe was edited since. Its panel closes then, as
      # it has nothing of the new text to show.
      private def recipe_counts_follow! : Nil
        @recipe_kept.runs.each do |id, state|
          counting = state.counting || next
          async_changed! if counting.drain
          next if id != @body_note_id || counting.text == @body_editor.text
          stop_recipe_count!(state)
          async_changed!
        end
      end

      # Stops every preview still counting: another notebook opens.
      private def stop_recipe_counts! : Nil
        @recipe_kept.runs.each_value { |state| stop_recipe_count!(state) if state.counting }
      end

      # Ends their work and leaves what is shown: burl is closing, and
      # `#write_manifest` describes the last frame after this.
      private def end_recipe_counts! : Nil
        @recipe_kept.runs.each_value(&.counting.try(&.stop!))
      end

      private def stop_recipe_count!(state : RecipeRunState) : Nil
        state.counting = nil
        state.panel = RecipePanel::None if state.panel.preview?
      end

      # The work, off the frame. A class method, so it cannot reach an
      # `App` ivar by accident: it reads only what it was given and its own
      # handle.
      def self.recipe_preview_job(path : String, plan : Array(Burl::Recipe::Run::Step), id : Int64, text : String,
                                  day : Time, counting : RecipeCounting,
                                  calls : Array(Burl::Recipe::Run::FirstCall)? = nil) : Array(Burl::Recipe::Run::Foresight)?
        recipe_counted(path, counting) do |notes|
          run = Burl::Recipe::Run.new(notes, plan, Burl::Recipe::Vocabulary.of(notes, {id, text}), day, pressed: true)
          recipe_count!(run, counting)
          sights = run.preview
          calls.try(&.concat(run.first_calls))
          sights
        end
      end

      def self.recipe_verb_preview_job(path : String, id : Int64, text : String, clause : Int32,
                                       values : Hash(String, Burl::Recipe::Run::Value), day : Time,
                                       counting : RecipeCounting) : Array(Burl::Recipe::Run::Foresight)?
        recipe_counted(path, counting) do |notes|
          vocabulary = Burl::Recipe::Vocabulary.of(notes, {id, text})
          made = Burl::Recipe::Run.verb_preview(notes, vocabulary, id, day, clause)
          # The frame already had the steps; a note changed since has none.
          next [] of Burl::Recipe::Run::Foresight if made.is_a?(String)
          run, slots = made
          recipe_count!(run, counting)
          run.preview_given(slots, values)
        end
      end

      # Runs the block on a read-only handle of its own, or not at all once
      # stopped; nil when stopped.
      private def self.recipe_counted(path : String, counting : RecipeCounting, &)
        # Stopped while it waited for the jobs before it.
        return nil if counting.stopped?
        reader = Burl::Database.open_reader(path)
        begin
          yield Burl::Notes.new(reader.db)
        rescue RecipeCounting::Stopped
          nil
        ensure
          reader.close
        end
      end

      private def self.recipe_count!(run : Burl::Recipe::Run, counting : RecipeCounting) : Nil
        run.progress = ->(line : Int32, count : Int32, label : String, word : String, said : Array(BurlRecipe::Run::Said)) do
          counting.report(RecipeCounting::Report.new(line, count, label, word, said))
          nil
        end
        run.each_item = -> { counting.check! }
      end

      # The compile landed: the preview it made replaces the counting state,
      # unless a newer preview has started since.
      private def recipe_preview_landed!(id : Int64, counting : RecipeCounting, sights : Array(Burl::Recipe::Run::Foresight),
                                         calls : Array(Burl::Recipe::Run::FirstCall) = [] of Burl::Recipe::Run::FirstCall) : Nil
        state = @recipe_kept.runs[id]? || return
        return unless state.counting.same?(counting)
        state.counting = nil
        state.landed_away = id != @body_note_id
        recipe_previewed!(state, sights)
        state.first_calls = calls
      end

      # A preview's steps, and what it counted for each list call.
      private def recipe_previewed!(state : RecipeRunState, sights : Array(Burl::Recipe::Run::Foresight)) : Nil
        state.foresight = sights
        state.previewed = sights.select(&.list_call).to_h { |sight| {sight.step.line, sight.passes.size} }
      end

      # --- preview lines ----------------------------------------------------

      # The preview while it counts: each list call counted so far, its
      # count, and its first item with what that item would change.
      private def recipe_counting_lines(counting : RecipeCounting, lines : Array({Int32, String, Symbol})) : Nil
        async_changed! if counting.drain
        counting.counts.keys.sort!.each do |line|
          count, first = counting.counts[line]
          lines << {0, "line #{line}   #{recipe_step_text(line)}", :bold}
          lines << {0, "v #{recipe_line_verb(line)}, counting...  #{count} so far", :list_head}
          first.each_with_index do |report, k|
            lines << {0, "#{report.word} #{k + 1}: #{report.label}", :list_item}
            recipe_said_texts(report.said).each { |text| lines << {0, text, :list_said} }
          end
          lines << {0, "...", :list_note} if count > first.size
        end
      end

      # A list call's preview (frames rl8-05 and rl8-06): its line, then one
      # row, closed by default, that opens to each item with what it would
      # change, show all past the first few, and the empty clause's line.
      # Steps after the call on the rest are listed last, from the last item
      # back (SLICE RL8 AC 4a).
      private def recipe_list_sight_lines(sight : Burl::Recipe::Run::Foresight, state : RecipeRunState,
                                          lines : Array({Int32, String, Symbol})) : Nil
        line = sight.step.line
        n = sight.passes.size
        open = state.lists_open.includes?(line)
        lines << {0, "line #{line}   #{recipe_step_text(line)}", :bold}
        lines << {0, "#{open ? "v" : ">"} #{sight.step.signature.label}, #{n} times\t#{open ? "close" : "open"}\u001F#{line}", :list_head}
        if reason = sight.reason
          lines << {0, reason, :list_fail}
        end
        return unless open
        word = sight.passes.first?.try(&.word) || "item"
        shown = state.lists_all.includes?(line) ? sight.passes : sight.passes.first(LIST_SHOWN)
        shown.each_with_index do |pass, k|
          lines << {0, "#{pass.word} #{k + 1}: #{pass.label}", :list_item}
          recipe_said_texts(pass.before).each { |text| lines << {0, text, :list_said} }
        end
        lines << {0, "show all #{n}\u001F#{line}", :list_all} if n > shown.size
        lines << {0, "no #{word}s left: changes nothing", :list_note}
        return if shown.all?(&.after.empty?)
        lines << {0, "then, from the last #{word} back:", :list_note}
        shown.each_with_index.to_a.reverse_each do |pass, k|
          lines << {0, "#{pass.word} #{k + 1}: #{pass.label}", :list_item}
          recipe_said_texts(pass.after).each { |text| lines << {0, text, :list_said} }
        end
      end

      # What a pass's steps would change, a line each, worded as the step
      # that changes it (frame rl8-06): a task's move names both notes, and
      # a row names the note and the row's cells.
      private def recipe_said_texts(said : Array(BurlRecipe::Run::Said)) : Array(String)
        said.flat_map do |each|
          changes = each.changes
          case each.verb
          when "tasks.move_one"
            from, to = changes.first?, changes.last?
            from && to ? ["would move it from #{recipe_note_title(from.note_id)} to #{recipe_note_title(to.note_id)}"] : recipe_change_texts(changes)
          when .starts_with?("rows.add_")
            changes.map { |change| "would add a row to #{recipe_note_title(change.note_id)}:  #{recipe_added_row(change)}" }
          else
            recipe_change_texts(changes)
          end
        end
      end

      # The row a table change adds, as its cells joined: the line of the
      # body after that the body before did not have.
      private def recipe_added_row(change : Burl::Verbs::Change) : String
        went = change.went
        added = change.came.find { |text| !went.includes?(text) } || ""
        added.strip.strip('|').split('|').map(&.strip).join(" | ")
      end

      # A recipe line as written, for a list call's preview (frame rl8-05).
      private def recipe_step_text(line : Int32) : String
        row = line - 1
        row < @body_editor.line_count ? @body_editor.line(row).strip : ""
      end

      # The verb a line calls, as a list call's row names it: its words
      # before the first slot ("File").
      private def recipe_line_verb(line : Int32) : String
        recipe_step_text(line).split.first? || ""
      end

      # --- drawing and clicks -----------------------------------------------

      # Draws one of a list call's preview lines, from the pane's left `x`:
      # the row with open or close after it as a link, an item, a change, a
      # note, show all as a link. False for any other line.
      private def draw_recipe_list_line(text : String, ink : Symbol, x : Int32, y : Int32) : Bool
        case ink
        when :list_head
          head, _, rest = text.partition('\t')
          draw_text(head, x + 36, y, MENU_FONT_SIZE, Chrome.ink)
          return true if rest.empty?
          word, _, line = rest.partition('\u001F')
          lx = x + 36 + measure_text(head, MENU_FONT_SIZE) + 24
          draw_recipe_list_link(word, lx, y, :toggle, line.to_i? || 0)
        when :list_all
          word, _, line = text.partition('\u001F')
          draw_recipe_list_link(word, x + 54, y, :all, line.to_i? || 0)
        when :list_item then draw_text(text, x + 54, y, MENU_FONT_SIZE, Chrome.ink)
        when :list_said then draw_text(text, x + 72, y, MENU_FONT_SIZE, Chrome.ink)
        when :list_note then draw_text(text, x + 54, y, MENU_FONT_SIZE, recipe_ink(:hint))
        when :list_fail then draw_text(text, x + 54, y, MENU_FONT_SIZE, recipe_ink(:fail))
        else                 return false
        end
        true
      end

      private def draw_recipe_list_link(word : String, x : Int32, y : Int32, action : Symbol, line : Int32) : Nil
        w = measure_text(word, MENU_FONT_SIZE)
        draw_text(word, x, y, MENU_FONT_SIZE, Palette.link)
        Raylib.draw_rectangle(x, y + MENU_FONT_SIZE + 1, w, 1, Palette.link)
        @list_links << {x, y, w, RUN_DOC_ROW, action, line}
      end

      # Called by the panel before it draws the preview, so the links are
      # this frame's.
      private def forget_list_links! : Nil
        @list_links = [] of {Int32, Int32, Int32, Int32, Symbol, Int32}
      end

      # A click on open, close or show all.
      private def recipe_list_link_clicked!(px : Int32, py : Int32) : Bool
        hit = @list_links.find { |x, y, w, h, _, _| px >= x && px < x + w && py >= y && py < y + h } || return false
        state = recipe_run_state || return false
        hit[4] == :all ? state.lists_all << hit[5] : recipe_list_toggle_line!(state, hit[5])
        true
      end

      private def recipe_list_toggle_line!(state : RecipeRunState, line : Int32) : Nil
        state.lists_open.includes?(line) ? state.lists_open.delete(line) : state.lists_open << line
      end

      # The scripts' open and show all: the first list call in the preview.
      def recipe_list_toggle! : Nil
        state = recipe_run_state || return
        line = state.foresight.find(&.list_call).try(&.step.line) || return
        recipe_list_toggle_line!(state, line)
      end

      def recipe_list_all! : Nil
        state = recipe_run_state || return
        # The preview's list call; else, in a run, the one step into shows
        # or the first that ran (frames rl8-10 and rl8-12).
        line = state.foresight.find(&.list_call).try(&.step.line) ||
               state.run.try { |run| (run.looking || run.records.find { |r| recipe_unrolled(r) }).try(&.step.line) } ||
               return
        state.lists_all << line
      end

      # "recipe-count-pause:N": the next preview's compile stops after
      # counting N items. "recipe-count-paused" waits, on the frame, until it
      # has, so the counting row the next frame draws is the same every run.
      def recipe_count_pause!(count : Int32) : Nil
        @recipe_count_pause = count
      end

      def recipe_count_paused! : Nil
        counting = recipe_run_state.try(&.counting) || return
        select
        when counting.paused.receive
        when timeout(Jobs::DRAIN_DEADLINE)
          raise "recipe-count-paused: the preview's compile never reached #{counting.pause_at}"
        end
      end

      # --- after a run -----------------------------------------------------

      # A list call's row in STEPS names how many items it went through
      # (frame rl8-14: "File, 4 tasks"); nil for any other step.
      private def recipe_list_ran(record : Burl::Recipe::Run::Record) : String?
        node = record.node
        return nil unless node.is_a?(BurlRecipe::Run::Plan::Unrolled)
        n = node.passes.size
        word = node.passes.first?.try(&.word) || "item"
        # burl's own by its title, "Add rows", not its words, "Add rows to".
        name = record.step.signature.burl_own? ? record.step.verb_title : record.step.signature.label
        "#{name}, #{n} #{n == 1 ? word : "#{word}s"}"
      end

      # Under a list call's row: what the preview counted, when the run went
      # through a different number (frame rl8-14).
      private def recipe_count_changed(record : Burl::Recipe::Run::Record) : String?
        node = record.node
        return nil unless node.is_a?(BurlRecipe::Run::Plan::Unrolled)
        previewed = recipe_run_state.try(&.previewed[record.step.line]?) || return nil
        ran = node.passes.size
        return nil if previewed == ran
        word = node.passes.first?.try(&.word) || "item"
        "The preview had #{previewed} #{previewed == 1 ? word : "#{word}s"}; #{ran} ran."
      end
    end
  end
end
