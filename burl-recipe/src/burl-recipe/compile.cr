module BurlRecipe
  class Run
    # The plan a compile makes: one node per step, in order (plan 430,
    # RL8, *Preview is a compile pass*; Paul, 2026-12-10: "We have an IR so
    # i imagine preview almost like a compile"). The preview draws a plan,
    # and a run compiles its own when it starts and follows that.
    #
    # A plan is a union of records, so a reader that leaves out a kind of
    # node does not compile (plan 430, review item 12).
    module Plan
      # A step that writes, stubbed: what it would change, what it cannot
      # predict, and the notes it would write. A step given a set lists
      # each item under it. `binds` and `bound` are the name it binds and
      # the value, when its verb names the slot it returns.
      record Write, step : Step, changes : Array(Change), unpredicted : Array(String),
        writes : Array(Int64), items : Array(Item) = [] of Item,
        binds : String? = nil, bound : Value? = nil, skipped : String? = nil

      # A step that reads a set and writes nothing, with what it read and
      # the notes it passed over.
      record Read, step : Step, value : Value, passed : Passed? = nil

      # A call to a verb note, and the plan of the steps it runs. `empty` is
      # set when the call is to a clause for a list and the list is empty,
      # so the clause for an empty list runs; `label` names the first item
      # of a list it goes through (a task's text, a row's key).
      record Call, step : Step, plan : Array(Node), empty : Bool = false, label : String? = nil,
        word : String = "item", given : {String, String}? = nil, items : Int32? = nil

      # A call going through a list (RL8): the call itself, each pass of
      # its clause for a list, one per item, and the call that reached the
      # clause for an empty list, in run order. Each pass holds the next in
      # its plan, as the call on the rest, so `call` holds them all and is
      # what runs; `passes` and `done` name them.
      record Unrolled, call : Call, passes : Array(Call), done : Call

      # A step that cannot be known before the run reaches it, because it
      # reads a name or a note that line `waits_on` sets. Line 0 is a value
      # you give, `name`. `writes` holds the notes it may write, so a later
      # read waits on it too. `adds` is what it will add to a note that line
      # makes, when its text is known.
      record Deferred, step : Step, waits_on : Int32, name : String? = nil,
        writes : Array(Int64) = [] of Int64, adds : Adds? = nil

      # A step that would fail, and why. A step given a set names the item
      # it fails at.
      record Refused, step : Step, reason : String, writes : Array(Int64) = [] of Int64,
        items : Array(Item) = [] of Item, failed_item : Int32? = nil

      alias Node = Write | Read | Call | Unrolled | Deferred | Refused

      # The notes a node may write, a call's from its whole plan.
      # Not by recursion: a list call's plan is as deep as its list is long.
      def self.writes(node : Node) : Array(Int64)
        found = [] of Int64
        waiting = [node] of Node
        while at = waiting.pop?
          case at
          in Write, Deferred, Refused then found.concat(at.writes)
          in Read                     then nil
          in Call                     then waiting.concat(at.plan)
          in Unrolled                 then waiting << at.call
          end
        end
        found.uniq!
      end
    end

    # The plan of the recipe's steps against the notebook as it is now,
    # writing nothing. `carry`, for a preview, shows each step after the
    # ones before it; a run's own plan is made as the notebook is.
    def compile(carry : Bool = false) : Array(Plan::Node)
      compile_plan(@records.map(&.step), carry: carry)
    end

    # A fresh compile of `steps`: no note counts as written yet.
    private def compile_plan(steps : Array(Step), unset : Array(String) = [] of String,
                             carry : Bool = false) : Array(Plan::Node)
      forget_writes!
      plan = [] of Plan::Node
      work = -> { plan = compile_steps(steps, unset) }
      carry ? @host.previewing { work.call } : @host.planning { work.call }
      plan
    end

    # Each step's node, in order. `unset` names slots no value was given
    # for: a step that reads one waits on line 0. The names steps bind
    # here are the compile's alone.
    private def compile_steps(steps : Array(Step), unset : Array(String) = [] of String) : Array(Plan::Node)
      outer, makers = @bindings, @makers
      pass = Opened.new(steps, @bindings.dup, patterns: @patterns)
      unset.each { |name| pass.waiting[name] = 0 }
      enter_scope(pass)
      steps.each do |step|
        @before_step.try(&.call)
        place(pass, step, compile_step(step, pass.waiting))
      end
      pass.plan
    ensure
      @bindings = outer if outer
      @makers = makers if makers
    end

    private def enter_scope(pass : Opened) : Nil
      @bindings = pass.bindings
      @patterns = pass.patterns
      @makers = pass.makers
    end

    # Steps being compiled in one scope: a recipe's, or those of one clause
    # a call reached. `at` is the next step, `waiting` the names that wait
    # on a line, and `since` how many writes came before the call on the
    # rest this pass now waits for.
    private class Opened
      getter steps : Array(Step)
      getter bindings : Hash(String, Value)
      getter plan = [] of Plan::Node
      getter waiting = {} of String => Int32
      getter call : Step?
      getter empty : Bool
      getter label : String?
      getter word : String
      # As `Frame#patterns` has them.
      getter patterns : Hash(String, Filled)
      getter makers = {} of String => Maker
      property at = 0
      property since = 0_i64

      def initialize(@steps, @bindings, @call = nil, @empty = false, @label = nil, @word = "item",
                     @patterns = {} of String => Filled)
      end
    end

    # Puts `node`, which `step` compiled to, next in the pass's plan. The
    # notes it writes are marked unless `marked` says that is done.
    private def place(pass : Opened, step : Step, node : Plan::Node, marked : Bool = false) : Nil
      mark(node, step.line) unless marked
      if name = step.bind
        bind_compiled(name, step, node, pass.waiting)
      end
      split_compiled(step, node, pass.waiting) unless step.split.empty?
      pass.plan << node
      pass.at += 1
    end

    # What a later step sees of the name `step` binds. A read binds what
    # it read. A read that waits on a line is known once that line has run,
    # so the name waits on it too (frame rl8-08). Any other step's name is
    # known once the step itself has run.
    private def bind_compiled(name : String, step : Step, node : Plan::Node, waiting : Hash(String, Int32)) : Nil
      if node.is_a?(Plan::Read)
        @bindings[name] = node.value
      elsif node.is_a?(Plan::Deferred) && reader?(step) && node.waits_on > 0
        waiting[name] = node.waits_on
      else
        waiting[name] = step.line
        @makers[name] = maker(step, node)
      end
    end

    # The names a step splits its value into (`#split`), as `#bind_compiled`
    # binds one: each takes its part of a read, and each waits as the read
    # does when the read cannot be known yet.
    private def split_compiled(step : Step, node : Plan::Node, waiting : Hash(String, Int32)) : Nil
      if node.is_a?(Plan::Read)
        split(step, node.value).each { |part| @bindings[part.name] = part.value }
      else
        step.split.each { |name| bind_compiled(name, step, node, waiting) unless name == NOTHING }
      end
    end

    private def compile_step(step : Step, waiting : Hash(String, Int32)) : Plan::Node
      return skip_call(step) if step.verb_note && @skips_calls
      if name = waited_name(step, waiting)
        return Plan::Deferred.new(step, waiting[name], name, reader?(step) ? [] of Int64 : slot_notes(step),
          adds: waiting[name] > 0 ? adds(step, name, waiting) : nil)
      end
      if note = step.verb_note
        # A read that goes into each verb once (`#background_first_calls`).
        return skip_call(step) unless @entered.try(&.add?({note, step.signature.line})) != false
        return compile_call(step)
      end
      if line = renamed_line(step)
        return Plan::Deferred.new(step, line, nil, reader?(step) ? [] of Int64 : slot_notes(step))
      end
      return compile_read(step) if reader?(step)
      verb = verb_of(step) || return Plan::Refused.new(step, "no verb runs this step")
      args = arguments(step) || return Plan::Refused.new(step, "a value cannot be read")
      preview = @host.preview(verb, args)
      binds, bound = binding_of(step, args)
      Plan::Write.new(step, preview.changes, preview.unpredicted, preview.changes.map(&.note_id).uniq!,
        binds: binds, bound: bound)
    rescue ex : Refused | PathMissing
      refused(step, ex)
    end

    # The node of a step that cannot be compiled now, for `ex`.
    private def refused(step : Step, ex : Exception) : Plan::Node
      if line = place_written(step, ex) || skipped_line(step)
        return Plan::Deferred.new(step, line, nil, reader?(step) ? [] of Int64 : slot_notes(step))
      end
      if step.skip && ex.is_a?(NotThere)
        return Plan::Write.new(step, [] of Change, [] of String, [] of Int64, skipped: "skipped: #{ex.said}")
      end
      Plan::Refused.new(step, "would fail: #{ex.message}", reader?(step) ? [] of Int64 : slot_notes(step))
    end

    # The line of the last step before `step` to write the note its place or
    # its table is in, or nil. One not found there now may be there once that
    # line has run, so the step waits on it. One found now is previewed as it
    # is, as any step that writes is.
    private def place_written(step : Step, ex : Exception) : Int32?
      return nil unless ex.is_a?(NotThere) || step.slots.any?(&.[0].part)
      slot_notes(step).compact_map { |note| written_line(note) }.max?
    end

    # A read of a note an earlier step writes waits on that step; any
    # other read is read now. A find across the notebook is read now too,
    # before any step writes, so the list is the same on every run (note
    # 3044).
    private def compile_read(step : Step) : Plan::Node
      line = slot_notes(step).compact_map { |note| written_line(note) }.max? unless Find.across?(step.signature)
      line = {line || 0, skipped_line(step) || 0}.max
      return Plan::Deferred.new(step, line) unless line.zero?
      @passed = nil
      value = read_set(step)
      note_nothing(step, value)
      # A split that cannot be made fails here, so the preview says so.
      split(step, value) unless step.split.empty?
      Plan::Read.new(step, value, @passed)
    end

    # A call: the verb note's own steps, compiled in a scope of its slots.
    # A call to a clause for a list picks the clause by the list's count
    # (`#compile_clause`), and the call that starts going through the list
    # (not the call on the rest inside it) is grouped as one `Unrolled`,
    # its passes and the empty clause that ends them named in run order.
    private def compile_call(step : Step) : Plan::Node
      return compile_clause(step) if step.list.nil? || step.rest
      @counting << {step.line, 0}
      call = begin
        compile_clause(step)
      rescue ex : OutOfRoom
        raise ex if @counting.size > 1
        raise Refused.new(NO_ROOM)
      ensure
        @counting.pop
      end
      passes = [] of Plan::Call
      at = call
      until at.empty
        passes << at
        following = at.plan.find { |node| node.is_a?(Plan::Call) && node.step.rest }
        break unless following.is_a?(Plan::Call)
        at = following
      end
      Plan::Unrolled.new(call, passes, at)
    end

    # A call, compiled. A clause that goes on with the rest of its list
    # reaches itself once an item, so a pass that waits for the rest is kept
    # in `open`, on the heap, and not on the program's stack: that is 8 MB,
    # and a list of about 2750 items filled it, which closes burl (Paul,
    # 2026-12-22, "No limit but what causes the crash?"). Each call's plan
    # holds the call on the rest where its step is, first, last or between.
    private def compile_clause(step : Step) : Plan::Call
      outer, patterns, makers, labels = @bindings, @patterns, @makers, @labels.size
      open = [open_pass(step)]
      while pass = open.last?
        enter_scope(pass)
        if following = pass.steps[pass.at]?
          @before_step.try(&.call)
          passing(pass.plan) if following.rest
          # Nor does that read go on with the rest of a list.
          if following.rest && @entered
            place(pass, following, skip_call(following))
            next
          end
          unless following.rest && waited_name(following, pass.waiting).nil?
            place(pass, following, compile_step(following, pass.waiting))
            next
          end
          begin
            pass.since = @writes
            open << open_pass(following)
          rescue ex : Refused | PathMissing
            place(pass, following, Plan::Refused.new(following, "would fail: #{ex.message}", slot_notes(following)))
          end
        else
          open.pop
          @labels.pop
          call = pass.call || step
          node = Plan::Call.new(call, pass.plan, pass.empty, pass.label, pass.word,
            given_of(call, pass.bindings, pass.label, pass.plan), items_of(call, pass.bindings))
          above = open.last? || return node
          enter_scope(above)
          rest = above.steps[above.at]
          wrote_since(above.since, rest.line)
          place(above, rest, node, marked: true)
        end
      end
      raise Refused.new("nothing to compile")
    ensure
      @bindings = outer if outer
      @patterns = patterns if patterns
      @makers = makers if makers
      @labels.truncate(0, labels) if labels
    end

    # The clause `step` calls, about to be compiled in its scope. For a
    # call to a clause for a list it is the clause for an empty list when
    # the list it is given is empty, and the clause for a list otherwise, so
    # the calls on the rest end where the list does.
    private def open_pass(step : Step) : Opened
      step.cut.try { |why| raise Refused.new(why) }
      scope = frame_bindings(step)
      check_shorter!(step, scope)
      steps = step.inner
      empty = false
      label = nil
      word = "item"
      if list = step.list
        value = scope[list.slot]?
        empty = list_size(value) == 0
        steps = empty ? list.empty : list.inner
        label = first_label(value)
        word = value.as?(SetValue).try(&.item_word) || "task"
      end
      patterns = frame_patterns(step)
      @labels << {label || "", word}
      Opened.new(steps, scope, step, empty, label, word, patterns)
    end

    # A call on the rest is given a shorter list than the clause making it
    # has, so the calls end. The linter marks a clause that may not
    # (`EmptyClause.rests`); one it missed would go round for ever, so it
    # stops here with the mark's words. A run compiles every call before it
    # makes it, so this stops the run too.
    # `@bindings` are the caller's.
    private def check_shorter!(step : Step, scope : Hash(String, Value)) : Nil
      return unless step.rest && (list = step.list)
      had = list_size(@bindings[list.slot]?) || return
      given = list_size(scope[list.slot]?) || return
      raise Refused.new(Linter::ONLY_ON_THE_REST) unless given < had
    end

    # How many items a list value holds, or nil for a value that is no list.
    private def list_size(value : Value?) : Int32?
      value.as?(SetValue).try(&.count)
    end

    # The notes `step`'s note slots name, those that can be read now, and
    # the note of a thing a name holds, which a place writes into.
    private def slot_notes(step : Step) : Array(Int64)
      step.slots.flat_map do |slot, token|
        # Rows from reads inside each note of its list.
        inside = slot.kind.notes? && step.signature.name == RowsFrom::NAME
        next [] of Int64 unless inside || slot.note? || slot.part.try(&.role.held?)
        begin
          case value = slot_value(slot, token)
          when Int64                                 then [value]
          when Notes                                 then value.items.map(&.id)
          when Task, HeadingItem, LineItem, CodeItem then [value.note]
          else                                            [] of Int64
          end
        rescue Refused | PathMissing
          [] of Int64
        end
      end
    end

    # How the preview draws a node: what it would change, what it cannot
    # predict, and why it cannot be previewed, when it cannot.
    def sight(node : Plan::Node) : Foresight
      none = [] of Change
      nothing = [] of String
      case node
      in Plan::Write
        Foresight.new(node.step, node.changes, node.unpredicted, node.skipped, node.binds, node.bound, items: node.items,
          skipped: !node.skipped.nil?)
      in Plan::Read
        Foresight.new(node.step, none, nothing, nil, node.step.bind, node.value, query: dated_query(node.step), passed: node.passed)
      in Plan::Call
        call_sight(node)
      in Plan::Unrolled
        begin
          own_sight(node, sight(node.call).copy_with(passes: node.passes.map { |pass| pass_of(pass) }, list_call: true))
        rescue OutOfRoom
          Foresight.new(node.call.step, none, nothing, "would fail: #{NO_ROOM}")
        end
      in Plan::Deferred
        reason = node.waits_on.zero? ? "needs a value for #{node.name}" : "known once line #{node.waits_on} has run"
        Foresight.new(node.step, none, nothing, reason, adds: node.adds)
      in Plan::Refused
        Foresight.new(node.step, none, nothing, node.reason, items: node.items, failed_item: node.failed_item)
      end
    end

    # A call's sight: its steps' changes in order. The first of them that
    # cannot be previewed gives the call its reason, naming its line in the
    # verb note; burl's own step, whose text is no note, gives it as is.
    # The calls on the rest are gone through from a list of what is left,
    # not each inside the one before.
    private def call_sight(call : Plan::Call) : Foresight
      changes = [] of Change
      unpredicted = [] of String
      reason = nil.as(String?)
      skipped = nil.as(String?)
      left = [] of {Step, Plan::Node}
      call.plan.reverse_each { |inner| left << {call.step, inner} }
      while found = left.pop?
        caller, node = found
        if node.is_a?(Plan::Call) && node.step.rest
          @each_item.try(&.call)
          check_room!
          under = node.step
          node.plan.reverse_each { |inner| left << {under, inner} }
          next
        end
        sight = sight(node)
        changes.concat(sight.changes)
        unpredicted.concat(sight.unpredicted)
        if sight.skipped
          skipped ||= sight.reason
          next
        end
        reason ||= sight.reason.try { |text| inside(caller, sight.step, text) }
      end
      # A call that would only skip says so.
      if reason.nil? && skipped && changes.empty?
        return Foresight.new(call.step, changes, unpredicted.uniq!, skipped, skipped: true)
      end
      # Each thing it cannot predict once, though every pass of a list says it.
      Foresight.new(call.step, changes, unpredicted.uniq!, reason)
    end

    # Why a call cannot go on, from the step in it that gave `reason`: the
    # line in the verb note, said once however many items down it is, and
    # burl's own step's reason as it is.
    private def inside(call : Step, step : Step, reason : String) : String
      return reason if step.rest || Stdlib.own_step?(call.verb_note)
      "line #{step.line} of #{call.verb_title}: #{reason}"
    end

    # Gives each record its node, and a call's record a record for each
    # node of its plan. A call that cannot be compiled yet, because it
    # waits on a line, still lists its steps as written, uncompiled, so
    # step-through can say "a verb note, 2 steps" before it is entered;
    # entering compiles them (`compile_entered`).
    private def attach(records : Array(Record), plan : Array(Plan::Node)) : Nil
      waiting = [{records, plan.map(&.as(Plan::Node))}]
      while pair = waiting.pop?
        pair[0].zip(pair[1]) do |record, node|
          record.node = node
          call = node.is_a?(Plan::Unrolled) ? node.call : node.as?(Plan::Call)
          if call
            record.children = call.plan.map { |inner| Record.new(inner_step(inner)) }
            waiting << {record.children, call.plan}
          elsif record.call?
            record.children = record.step.inner.map { |inner| Record.new(inner) }
          end
        end
      end
    end

    private def inner_step(node : Plan::Node) : Step
      case node
      in Plan::Write, Plan::Read, Plan::Call, Plan::Deferred, Plan::Refused then node.step
      in Plan::Unrolled                                                     then node.call.step
      end
    end

    # Set for a run that goes straight through: its start plans no further
    # than its first list call. That call is planned when the run enters it
    # (`#compile_entered`), which may be off the window, and each step after it
    # reads and writes as it runs: a read planned ahead of the list would not
    # see what the list left (note 2897 unit 6).
    property? plans_lists_late = false

    # Compiles the recipe when the run starts, against the notebook as it
    # is then (edge 2 of the form A ruling): the run follows this plan, not
    # the one a preview drew.
    private def compile_start! : Nil
      late = plans_lists_late? ? @records.index { |record| list_call?(record) } : nil
      planned = late ? @records[0...late] : @records
      attach(planned, compile_plan(planned.map(&.step)))
      # The rest still list a call's steps as written.
      @records.skip(planned.size).each do |record|
        record.children = record.step.inner.map { |inner| Record.new(inner) } if record.call?
      end
    end

    # A call's records, compiled when the run reaches a call its start
    # could not compile: against the notebook as it is then, and the names
    # bound where the call is made.
    private def compile_entered(record : Record) : Nil
      node = record.node
      return if node.is_a?(Plan::Call) || node.is_a?(Plan::Unrolled)
      forget_writes!
      @host.planning { attach([record], [compile_call(record.step)]) }
    end
  end
end

module BurlRecipe
  class Run
    # What a compile says while it goes through a list call, so a preview
    # can show the call being counted before the compile ends (RL8, frame
    # rl8-07): the line of the call, how many items it has counted, the
    # item just counted and what it is ("task", "row"), and what that
    # item's steps before the call on the rest would change, each said by
    # its built-in. Called from the thread that compiles.
    alias Progress = Proc(Int32, Int32, String, String, Array(Said), Nil)

    property progress : Progress? = nil

    # Called at each item of a list, both while a preview plans the item and
    # while it reads what the item would change. It raises to end the
    # preview there.
    property each_item : Proc(Nil)? = nil

    # The list calls being compiled, innermost last, each with its line
    # and how many items it has counted; and each clause's first item.
    @counting = [] of {Int32, Int32}
    @labels = [] of {String, String}

    # One item of the innermost list call counted: its clause has compiled
    # its steps up to the call on the rest (`plan`).
    private def passing(plan : Array(Plan::Node)) : Nil
      @each_item.try(&.call)
      check_room!
      line, count = @counting.last? || return
      count += 1
      @counting[-1] = {line, count}
      report = @progress || return
      label, word = @labels.last? || {"", "item"}
      report.call(line, count, label, word, plan.flat_map { |node| said(node) })
    end

    # How a preview names a list's first item: a task's text, a row's key,
    # a file's name.
    private def first_label(value : Value?) : String?
      value.as?(SetValue).try(&.first_label)
    end

    # One pass of a list call, as its preview shows it: the changes of its
    # steps before the call on the rest, and of those after it.
    private def pass_of(pass : Plan::Call) : Pass
      at = pass.plan.index { |node| node.is_a?(Plan::Call) && node.step.rest }
      before = at ? pass.plan[0...at] : pass.plan
      after = at ? pass.plan[(at + 1)..] : [] of Plan::Node
      Pass.new(pass.label || "", pass.word, before.flat_map { |n| said(n) }, after.flat_map { |n| said(n) })
    end

    # Each built-in step under `node` that would write, with its changes,
    # in run order.
    private def said(node : Plan::Node) : Array(Said)
      found = [] of Said
      waiting = [node] of Plan::Node
      while at = waiting.pop?
        case at
        in Plan::Write
          found << Said.new(at.step.signature.name, at.changes) unless at.changes.empty?
        in Plan::Call                                then at.plan.reverse_each { |inner| waiting << inner }
        in Plan::Unrolled                            then waiting << at.call
        in Plan::Read, Plan::Deferred, Plan::Refused then nil
        end
      end
      found
    end
  end
end
