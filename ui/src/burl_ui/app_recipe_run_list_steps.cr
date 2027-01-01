require "./app"

module Burl
  module UI
    # Stepping through a list call, in the RUN panel (plan 430, RL8 unit
    # 3b2; frames rl8-09, rl8-10, rl8-12, rl8-15 and rl8-16). A list call is
    # one write (REVIEW 2468 item 4), so step-through never pauses between
    # its items: NEXT says so before it, step into shows its list clause
    # and each item read-only, and after it the call's changes are listed
    # under it, or the item it failed at, or the one undo that took it all
    # back.
    @[Part("window")]
    class App
      # How many items step into's read-only view lists before show all,
      # the first with the list clause's steps under it (frame rl8-10).
      LIST_LOOK_ITEMS = 2

      # How many of a list call's changes are listed before show all
      # (frame rl8-12: two tasks, a move and a row each).
      LIST_CHANGES_SHOWN = 4

      # A list call's plan, or nil for any other step.
      private def recipe_unrolled(record : Burl::Recipe::Run::Record) : BurlRecipe::Run::Plan::Unrolled?
        record.node.as?(BurlRecipe::Run::Plan::Unrolled)
      end

      private def recipe_list_word(node : BurlRecipe::Run::Plan::Unrolled) : String
        node.passes.first?.try(&.word) || "item"
      end

      # "500 tasks", "1 task".
      private def recipe_list_noun(count : Int32, word : String) : String
        count == 1 ? "1 #{word}" : "#{count} #{word}s"
      end

      # The verb note's lines, as written, for the list clause's own text.
      private def recipe_verb_body_lines(step : Burl::Recipe::Run::Step) : Array(String)?
        id = step.verb_note || return nil
        # burl's own verbs are text that ships with burl, not a note.
        return BurlRecipe::Stdlib.text(id).try(&.split('\n')) if BurlRecipe::Stdlib.own?(id)
        state = recipe_run_state
        if kept = state.try(&.verb_lines[id]?)
          return kept
        end
        lines = @notes.find(id).try(&.body.split('\n')) || return nil
        state.verb_lines[id] = lines if state
        lines
      end

      # How many clauses the verb a list call calls has: the `Verb:` heads
      # of its note that read as its list clause's words (frame rl8-09, "a
      # verb note, 3 clauses").
      private def recipe_clause_count(step : Burl::Recipe::Run::Step) : Int32?
        list = step.list || return nil
        lines = recipe_verb_body_lines(step) || return nil
        head = lines[list.line - 1]?.try(&.strip) || return nil
        words = "#{head.split('{').first.rstrip} "
        lines.count(&.strip.starts_with?(words))
      end

      # --- before it: NEXT (frame rl8-09) -----------------------------------

      # NEXT, paused before a list call: what it is given, with each list's
      # count, that it writes all of its items or none, and what step and
      # step into would do. Nil for any other call.
      private def recipe_next_list_lines(run : Burl::Recipe::Run, call : Burl::Recipe::Run::Record) : Array({String, Symbol})?
        counted = recipe_list_count(run, call) || return nil
        word, given_count = counted
        values = call.step.slots.map do |slot, token|
          value = run.frames.last.bindings[token.text]?
          count = value.as?(BurlRecipe::SetValue).try { |set| " (#{set.noun})" } || ""
          "#{slot.name} = #{token.text}#{count}"
        end
        given = values.empty? ? "" : " with #{values.join(", ")}"
        # burl's own: its clauses are burl's, shown as rl8-17 draws them.
        clauses = call.step.signature.burl_own? ? "burl's clauses" : "its list clause"
        lines = [recipe_next_heading,
                 {"line #{call.step.line} calls #{call.step.verb_title}#{given}.", :ink},
                 {"It writes all #{recipe_list_noun(given_count, word)} or none.", :hint}]
        return lines unless recipe_offers_step?
        lines << {"step runs it and pauses after it.", :hint}
        lines << {"step into shows #{clauses} and each #{word} first, read-only, then runs it the same way.", :hint}
      end

      # A list call's item word and count: from its plan, or, where the run has
      # not planned it yet, from the list it is given.
      private def recipe_list_count(run : Burl::Recipe::Run, call : Burl::Recipe::Run::Record) : {String, Int32}?
        if node = recipe_unrolled(call)
          return {recipe_list_word(node), node.passes.size}
        end
        list = call.step.list
        return nil unless list && call.node.nil?
        _, token = call.step.slots.find { |(slot, _)| slot.name == list.slot } || return nil
        set = run.frames.last.bindings[token.text]?.as?(BurlRecipe::SetValue) || return nil
        {set.count.zero? ? "item" : set.item_word, set.count}
      end

      # --- step into: read-only (frame rl8-10) ------------------------------

      # Under the list call step into is showing: its list clause's steps
      # under the first item, the next item, show all, and the empty
      # clause, all read-only. Nothing here pauses.
      private def recipe_looking_step_lines(record : Burl::Recipe::Run::Record, pad : String) : Array({String, Symbol})
        own = record.step.signature.burl_own?
        # burl's own text says whose it is (frame rl8-17).
        lines = [{"#{pad}    #{own ? "burl's own, read-only" : "read-only: nothing here pauses"}", :hint}] of {String, Symbol}
        node = recipe_unrolled(record) || return recipe_own_step_lines(record, pad, lines)
        list = record.step.list || return lines
        word = recipe_list_word(node)
        all = recipe_run_state.try(&.lists_all.includes?(record.step.line)) || false
        shown = node.passes.first(all ? recipe_panel_rows : LIST_LOOK_ITEMS)
        body = recipe_verb_body_lines(record.step)
        shown.each_with_index do |pass, k|
          lines << {"#{pad}    #{word} #{k + 1}: #{pass.label}", :ink}
          next unless k.zero?
          list.inner.each do |inner|
            text = body.try(&.[inner.line - 1]?).try(&.strip) || inner.signature.label
            # A call to the verb's clause for one item says so; the call on
            # the rest does not, as it goes on with the list.
            one = !inner.verb_note.nil? && inner.list.nil? && !inner.rest && inner.verb_note == record.step.verb_note
            # burl's own clause calls the host's step for one item
            # (`Move task to n`), the only step that neither reads (Decompose)
            # nor is the call on the rest.
            one ||= own && inner.signature.origin.built_in? && !BurlRecipe::TaskSets.reader?(inner.signature.name)
            lines << {"#{pad}    #{text}#{one ? "  (one #{word})" : ""}", :hint}
          end
        end
        lines << {"#{pad}    show all #{node.passes.size}", :steps_all} if !all && node.passes.size > shown.size
        lines << {"#{pad}    no #{word}s left: changes nothing", :hint}
        lines
      end

      # Under burl's own step that is no list, while step into shows it
      # (`Move open tasks of`, RL8 unit 4b2): its steps as its text writes
      # them, read-only, onto `lines`. Nothing goes through a list here; its
      # Move does, as one write, when it runs.
      private def recipe_own_step_lines(record : Burl::Recipe::Run::Record, pad : String,
                                        lines : Array({String, Symbol})) : Array({String, Symbol})
        return lines unless BurlRecipe::Stdlib.own_step?(record.step.verb_note)
        body = recipe_verb_body_lines(record.step)
        record.children.each do |child|
          text = body.try(&.[child.step.line - 1]?).try(&.strip) || child.step.signature.label
          lines << {"#{pad}    #{text}", :hint}
        end
        lines
      end

      # The right column while step into shows a list call: which verb,
      # its list clause's head, and what step and continue do now.
      private def recipe_looking_detail_lines(record : Burl::Recipe::Run::Record) : Array({String, Symbol})
        node = recipe_unrolled(record)
        word = node.try { |n| recipe_list_word(n) } || "item"
        noun = node.try { |n| recipe_list_noun(n.passes.size, word) } || "its #{word}s"
        body = recipe_verb_body_lines(record.step)
        head = if list = record.step.list
                 body.try(&.[list.line - 1]?)
               elsif BurlRecipe::Stdlib.own_step?(record.step.verb_note)
                 # burl's own step that is no list: the head of its one clause.
                 body.try(&.find(&.lstrip.starts_with?("Verb:")))
               end
        line = record.step.line
        if record.step.signature.burl_own?
          return recipe_own_looking_lines(record, head, noun)
        end
        lines = [{"INSIDE  #{record.step.verb_title}, called from line #{line}", :next}] of {String, Symbol}
        if head
          lines << {"its list clause:", :hint}
          lines << {head.strip, :hint}
        end
        lines << {"", :ink}
        lines << {"WHAT STEP DOES NOW", :hint}
        lines << {"step and continue run all #{noun} as one write, then pause after line #{line}.", :ink}
        lines << {"A failure on any #{word} writes none of them.", :hint}
        lines
      end

      # The same, for burl's own list step (frame rl8-17): whose text it
      # is, that it cannot be edited, and what step does to the whole list.
      # burl's own step that is no list says the first two only.
      private def recipe_own_looking_lines(record : Burl::Recipe::Run::Record, head : String?,
                                           noun : String) : Array({String, Symbol})
        step = BurlRecipe::Stdlib.own_step?(record.step.verb_note)
        lines = [{"INSIDE  #{record.step.verb_title}, burl's own #{step ? "step" : "list step"}", :next}] of {String, Symbol}
        lines << {"#{head.strip}, which ships with burl and cannot be edited", :hint} if head
        # A step that is no list writes as one step does (W2, RL8 unit 4b2).
        return lines if step
        lines << {"", :ink}
        lines << {"WHAT STEP DOES NOW", :hint}
        does = case record.step.verb_note
               when BurlRecipe::Stdlib::MOVE, BurlRecipe::Stdlib::MOVE_UNDER then "move all #{noun}"
               when .in?(BurlRecipe::Stdlib::ADDS_ROWS)                      then "add a row for all #{noun}"
               when .in?(BurlRecipe::Stdlib::SETS), .in?(BurlRecipe::Stdlib::CLEARS)
                 "change all #{noun}"
               when .in?(BurlRecipe::Stdlib::DELETES.values) then "delete all #{noun}"
               else                                               "make a note for all #{noun}"
               end
        lines << {"step and continue #{does} as one write.", :ink}
        lines
      end

      # --- after it: THIS STEP'S CHANGE or CHANGES (rl8-12, rl8-15) ---------

      # The right column from its heading down after a list call ran or
      # failed; nil for any other step, and for one not run yet.
      private def recipe_list_detail_lines(state : RecipeRunState, run : Burl::Recipe::Run,
                                           focus : Burl::Recipe::Run::Record) : Array({String, Symbol})?
        node = recipe_unrolled(focus) || return nil
        # burl's own list steps keep rl4's and rl5's look (Paul, REVIEW
        # 2727, (a)): app_recipe_run_sets.cr and _tasks.cr draw them.
        return nil if focus.step.signature.burl_own?
        return recipe_list_failed_lines(run, focus, node) if focus.outcome.failed?
        return nil unless focus.outcome.written? || focus.outcome.already_done? || focus.outcome.skipped?
        word = recipe_list_word(node)
        # One that only reads wrote nothing, so it was no one write (frame
        # readstep-02 D).
        reads = recipe_gives_text(focus.step, focus.read) unless focus.outcome.skipped?
        lines = [{"THIS STEP'S CHANGE", :hint},
                 {"line #{focus.step.line} called #{focus.step.verb_title}, which went through " \
                  "#{recipe_list_noun(node.passes.size, word)}#{reads ? "" : " in one write"}:", :hint}]
        all = state.lists_all.includes?(focus.step.line)
        shown, total = recipe_done_in_view(focus, all ? recipe_panel_rows : LIST_CHANGES_SHOWN)
        shown.each { |text| lines << {"+ #{text}", :ok} }
        lines << {"show all #{total} changes", :changes_all} if !all && total > shown.size
        if total == 0
          lines << (reads ? {reads, :hint} : {focus.reason || "nothing to do: it was already done", :ok})
        end
        lines
      end

      # The rows the panel can show from its top to the window's foot. No list
      # in it is worded past them: it is worded again on every frame drawn.
      private def recipe_panel_rows : Int32
        content_h // RUN_DOC_ROW
      end

      # A list call that has run, gone through once: the steps that wrote, and
      # how many lines they are. A call's steps do not change once it has run.
      @done_list : {Burl::Recipe::Run::Record, Array(Burl::Recipe::Run::Record), Int32}?

      private def recipe_done_list(focus : Burl::Recipe::Run::Record)
        if (kept = @done_list) && kept[0].same?(focus)
          return kept
        end
        written = focus.leaves.select(&.outcome.written?)
        @done_list = {focus, written, written.sum { |leaf| recipe_done_count(leaf) }}
      end

      # The first `rows` of what a list call's steps did, and how many there are
      # in all: the rest are counted, not worded.
      private def recipe_done_in_view(focus : Burl::Recipe::Run::Record, rows : Int32) : {Array(String), Int32}
        _, written, total = recipe_done_list(focus)
        shown = [] of String
        written.each do |leaf|
          break if shown.size >= rows
          shown.concat(recipe_done_texts(leaf))
        end
        {shown.first(rows), total}
      end

      # `#recipe_done_texts(leaf).size` without its words: a move of one task and
      # an added row are one line, and a file moved between notes is one line for
      # its two changes.
      private def recipe_done_count(leaf : Burl::Recipe::Run::Record) : Int32
        name = leaf.step.signature.name
        return 1 if name == "tasks.move_one" || name.starts_with?("rows.add_")
        moved = leaf.changes.count do |gone|
          gone.field == "attachment" && gone.after.nil? &&
            leaf.changes.any? { |c| c.field == "attachment" && c.before.nil? && c.after == gone.before }
        end
        leaf.changes.size - moved
      end

      # What one built-in step under a list call did, worded as done: a
      # task's move names the task and where it went, a row the note and
      # the task (frame rl8-12).
      private def recipe_done_texts(leaf : Burl::Recipe::Run::Record) : Array(String)
        label = recipe_item_label(leaf)
        case leaf.step.signature.name
        when "tasks.move_one"
          to = leaf.changes.last?
          return ["move #{label} to #{recipe_note_title(to.note_id)}"] if label && to
        when .starts_with?("rows.add_")
          into = leaf.changes.first?
          return ["add a row to #{recipe_note_title(into.note_id)}: #{label}"] if label && into
        end
        recipe_change_texts(leaf.changes).map(&.sub("would ", ""))
      end

      # What a built-in step for one item was given, in a few words: a task's
      # text, a row's first cell or a note's title. A step for a task or a row
      # names the note it goes to as well, so a note is the item only when the
      # step has neither; then it is the last one, `Add a row to` the first.
      private def recipe_item_label(leaf : Burl::Recipe::Run::Record) : String?
        slots = leaf.step.slots.reverse
        slot = slots.find { |(each, _)| each.kind.task? || each.kind.row? } ||
               slots.find { |(each, _)| each.kind.note? } || return nil
        case value = leaf.bindings[slot[1].text]?
        when BurlRecipe::Task then value.text
        when BurlRecipe::Row  then value.key
        when Int64            then recipe_panel_title(value)
        end
      end

      # Which item a failed list call failed at, counted from 1: each call
      # on the rest on the way down to the failure is one item further on.
      private def recipe_list_failed_at(record : Burl::Recipe::Run::Record) : Int32
        at = 1
        current = record
        while child = current.children.find(&.outcome.failed?)
          break unless child.step.rest
          at += 1
          current = child
        end
        at
      end

      # STEPS' row for a failed list call: "failed at task 37" (rl8-15).
      private def recipe_list_failed_text(record : Burl::Recipe::Run::Record) : String?
        node = recipe_unrolled(record) || return nil
        # burl's own list steps keep rl4's "failed" (REVIEW 2727, (a)).
        return nil if record.step.signature.burl_own?
        "failed at #{recipe_list_word(node)} #{recipe_list_failed_at(record)}"
      end

      # CHANGES after a list call failed at an item (frame rl8-15): the
      # item and why, that nothing of the call was written and so the items
      # before it were not either, and that the steps before only read.
      private def recipe_list_failed_lines(run : Burl::Recipe::Run, focus : Burl::Recipe::Run::Record,
                                           node : BurlRecipe::Run::Plan::Unrolled) : Array({String, Symbol})
        word = recipe_list_word(node)
        at = recipe_list_failed_at(focus)
        reason = focus.leaves.find(&.outcome.failed?).try(&.reason) || focus.reason || "it failed"
        lines = [{App::SET_HEADING, :hint}, {"#{word} #{at}: #{reason}", :fail}] of {String, Symbol}
        whole = "#{focus.step.verb_title} writes all #{recipe_list_noun(node.passes.size, word)} or none"
        earlier = case at
                  when 1 then nil
                  when 2 then "#{word} 1 was"
                  else        "#{word}s 1 to #{at - 1} were"
                  end
        said = earlier ? "#{whole}, so #{earlier} not #{recipe_not_kept_word(focus)} either." : "#{whole}."
        if run.wrote?
          lines << {"#{recipe_written_lines(run).capitalize} and stay written.", :ink}
          lines << {said, :ink}
        else
          lines << {"#{App::TASKS_NOTHING} #{said}", :ink}
        end
        before = run.records.take_while { |record| !record.same?(focus) }
        if !before.empty? && before.all?(&.outcome.read?)
          lines << {"", :ink}
          lines << {recipe_only_read_text(before), :hint}
        end
        lines
      end

      # The word for what a failed list call's earlier items would have
      # done: "moved" when they moved tasks, else "written".
      private def recipe_not_kept_word(record : Burl::Recipe::Run::Record) : String
        names = record.leaves.select(&.outcome.not_kept?).map(&.step.signature.name)
        names.includes?("tasks.move_one") ? "moved" : "written"
      end

      # "Lines 3 to 5 wrote nothing; they only read." (frame rl8-15).
      private def recipe_only_read_text(records : Array(Burl::Recipe::Run::Record)) : String
        first, last = records.first.step.line, records.last.step.line
        return "Line #{first} wrote nothing; it only read." if records.size == 1
        "Lines #{first} to #{last} wrote nothing; they only read."
      end

      # --- undone (frame rl8-16) --------------------------------------------

      # After an undo, what it took back together: ", the 500 tasks of line
      # 6 together", for each list call the run went through.
      private def recipe_undone_lists(run : Burl::Recipe::Run) : String
        parts = run.records.compact_map do |record|
          node = recipe_unrolled(record) || next
          # burl's own list steps keep rl5's undo line (REVIEW 2727, (a)).
          next if node.passes.empty? || record.step.signature.burl_own?
          "the #{recipe_list_noun(node.passes.size, recipe_list_word(node))} of line #{record.step.line}"
        end
        parts.empty? ? "" : ", #{parts.join(" and ")} together"
      end
    end
  end
end
