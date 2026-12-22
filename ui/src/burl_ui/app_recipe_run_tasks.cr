require "./app"

module Burl
  module UI
    # A step that acts on tasks, in the RUN panel (plan 430, RL5; REVIEW
    # 2150 item 4, frames rl5-01 to rl5-04 v2, with Paul's rule against a
    # second clause that only restates the first). CHANGES lists each task
    # in bold, once, with what happened to it under it: "moved from Inbox
    # to Today", "added to Moved", "already in Today". A call to a verb
    # whose steps act on the tasks, such as ADR-0064's Move and log, lists
    # each task once with every step's words under it.
    class App
      # The words under CHANGES when the step had no tasks to act on.
      TASKS_NONE = "No new tasks."
      # After a task fails, when the run wrote nothing at all.
      TASKS_NOTHING = "Nothing changed."

      # "Undo puts both back.": the run panel's line under a run that
      # moved tasks, naming how many.
      def self.tasks_undo_text(count : Int32) : String
        case count
        when 1 then "Undo puts it back."
        when 2 then "Undo puts both back."
        else        "Undo puts all #{count} back."
        end
      end

      # Whether `step` acts on tasks it is given: a built-in with a tasks
      # slot, or a call to a verb that takes tasks. The steps that read
      # tasks only bind them, so they are not.
      private def task_set_step?(step : Burl::Recipe::Run::Step) : Bool
        return false if step.signature.origin.built_in? && BurlRecipe::TaskSets.reader?(step.signature.name)
        step.slots.any? { |slot, _| slot.kind.tasks? }
      end

      # The records under `record` that went through tasks, in run order:
      # itself, or a call's steps. burl's own Move and Add rows are list
      # calls whose record lists each task (`Record#items`), so they are
      # read whole, not through the steps they ran for each task (REVIEW
      # 2727, (a)).
      private def task_leaves(record : Burl::Recipe::Run::Record) : Array(Burl::Recipe::Run::Record)
        found = [] of Burl::Recipe::Run::Record
        waiting = [record]
        while one = waiting.pop?
          tasks = task_set_step?(one.step)
          if one.call? && !(tasks && one.step.signature.burl_own?)
            one.children.reverse_each { |child| waiting << child }
          elsif tasks
            found << one
          end
        end
        found
      end

      # How many tasks `record` acted on, counted once each: "2 tasks".
      def recipe_task_count(record : Burl::Recipe::Run::Record) : String?
        return nil unless task_set_step?(record.step)
        labels = task_leaves(record).flat_map { |leaf| task_fates(leaf).map(&.label) }.uniq!
        labels.size == 1 ? "1 task" : "#{labels.size} tasks"
      end

      # The right column from CHANGES down, after a step that acted on
      # tasks ran or failed; nil for any other step.
      private def recipe_task_detail_lines(run : Burl::Recipe::Run,
                                           focus : Burl::Recipe::Run::Record?) : Array({String, Symbol})?
        return nil unless focus && task_set_step?(focus.step)
        return nil if focus.outcome.pending?
        lines = [{App::SET_HEADING, :hint}] of {String, Symbol}
        leaves = task_leaves(focus)
        if failed = leaves.find(&.outcome.failed?)
          lines << {set_reason(failed.reason || "it failed"), :fail}
          lines << (run.wrote? ? {"#{recipe_written_lines(run).capitalize} and stay written.", :ink} : {TASKS_NOTHING, :ink})
          return lines
        end
        words = {} of String => Array(String)
        fates = leaves.flat_map { |leaf| task_fates(leaf) }
        fates.each { |fate| (words[fate.label] ||= [] of String) << fate.words }
        if words.empty?
          lines << {TASKS_NONE, :ink}
          return lines
        end
        words.each do |label, said|
          lines << {label, :bold}
          said.uniq.each { |text| lines << {"#{App::SET_INDENT}#{text}", :ok} }
        end
        moved = fates.select(&.wrote).map(&.label).uniq!
        unless moved.empty?
          lines << {"", :ink}
          lines << {App.tasks_undo_text(moved.size), :ink}
        end
        lines
      end

      # What became of one task: its text, that in a few words, and whether
      # the step wrote something for it.
      private record TaskFate, label : String, words : String, wrote : Bool

      # What became of each task `leaf` was given, in order. Delete and the
      # moves to a place take a list whole and write each note once, so they
      # have no items: their changes name each task.
      private def task_fates(leaf : Burl::Recipe::Run::Record) : Array(TaskFate)
        unless leaf.items.empty?
          return leaf.items.map { |item| TaskFate.new(item.label, task_change_words(leaf, item), !item.done.nil?) }
        end
        named = leaf.changes.compact_map do |change|
          text = change.before || next
          title = recipe_note_title(change.note_id)
          case change.field
          when "deleted" then TaskFate.new(text, "deleted from #{title}", !leaf.done.nil?)
          when "moved"   then TaskFate.new(text, "moved #{change.after} in #{title}", !leaf.done.nil?)
          end
        end
        return named unless named.empty? && Burl::Verbs::TasksPlace::NAMES.includes?(leaf.step.signature.name)
        leaf.step.slots.flat_map do |slot, token|
          tasks = slot.kind.tasks? ? leaf.bindings[token.text]?.as?(BurlRecipe::Tasks) : nil
          tasks ? tasks.item_labels.map { |text| TaskFate.new(text, "already there", false) } : [] of TaskFate
        end
      end

      # What a step did to one task, in a few words.
      private def task_change_words(leaf : Burl::Recipe::Run::Record, item : Burl::Recipe::Run::Item) : String
        if item.changes.empty?
          return "unchanged" unless leaf.step.slots.any? { |(slot, _)| slot.kind.note? }
          return "already in #{task_target_title(leaf)}"
        end
        titles = item.changes.map { |change| @notes.find(change.note_id).try(&.title) || "note #{change.note_id}" }
        case leaf.step.verb_note
        when BurlRecipe::Stdlib::MOVE            then "moved from #{titles.first} to #{titles.last}"
        when .in?(BurlRecipe::Stdlib::ADDS_ROWS) then "added to #{titles.first}"
        else                                          recipe_change_texts(item.changes).first.sub("would ", "")
        end
      end

      # The title of the note a step's note slot names, as the step held it.
      private def task_target_title(leaf : Burl::Recipe::Run::Record) : String
        leaf.step.slots.each do |slot, token|
          next unless slot.kind.note?
          if ref = token.ref
            return ref.target
          end
          id = leaf.bindings[token.text]?.as?(Int64)
          return @notes.find(id).try(&.title) || token.text if id
        end
        "it"
      end
    end
  end
end

module Burl
  module UI
    class App
      # Where each set binding's show or hide link was drawn this frame,
      # with the binding's name, for a click (plan 430 RL5, frame rl5-01 v2).
      # Written only in this file; the panel empties it each frame through
      # `#forget_binding_links!`, as burl-seams asks.
      @binding_links = [] of {Int32, Int32, Int32, Int32, String}

      private def forget_binding_links! : Nil
        @binding_links = [] of {Int32, Int32, Int32, Int32, String}
      end

      # A set binding's line: its name, kind and count, then show or hide
      # after a gap, drawn as a link.
      private def draw_binding_link_line(text : String, x : Int32, y : Int32) : Nil
        head, _, link = text.partition('\t')
        draw_text(head, x, y, MENU_FONT_SIZE, recipe_ink(:ink))
        lx = x + measure_text(head, MENU_FONT_SIZE) + 24
        w = measure_text(link, MENU_FONT_SIZE)
        draw_text(link, lx, y, MENU_FONT_SIZE, Palette.link)
        Raylib.draw_rectangle(lx, y + MENU_FONT_SIZE + 1, w, 1, Palette.link)
        @binding_links << {lx, y, w, RUN_DOC_ROW, head.split.first? || ""}
      end

      # A click on a set binding's show or hide opens its list, one task
      # a line, or folds it back to its first tasks.
      private def recipe_binding_link_clicked!(px : Int32, py : Int32) : Bool
        hit = @binding_links.find { |x, y, w, h, _| px >= x && px < x + w && py >= y && py < y + h } || return false
        state = recipe_run_state || return false
        name = hit[4]
        state.sets_open.includes?(name) ? state.sets_open.delete(name) : state.sets_open << name
        true
      end
    end
  end
end
