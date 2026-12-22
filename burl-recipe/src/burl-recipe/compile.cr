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
        binds : String? = nil, bound : Value? = nil

      # A step that reads a set and writes nothing, with what it read.
      record Read, step : Step, value : Value

      # A call to a verb note, and the plan of the steps it runs. `empty` is
      # set when the call is to a clause for a list and the list is empty,
      # so the clause for an empty list runs; `label` names the first item
      # of a list it goes through (a task's text, a row's key).
      record Call, step : Step, plan : Array(Node), empty : Bool = false, label : String? = nil,
        word : String = "item"

      # A call going through a list (RL8): the call itself, each pass of
      # its clause for a list, one per item, and the call that reached the
      # clause for an empty list, in run order. Each pass holds the next in
      # its plan, as the call on the rest, so `call` holds them all and is
      # what runs; `passes` and `done` name them.
      record Unrolled, call : Call, passes : Array(Call), done : Call

      # A step that cannot be known before the run reaches it, because it
      # reads a name or a note that line `waits_on` sets. Line 0 is a value
      # you give, `name`. `writes` holds the notes it may write, so a later
      # read waits on it too.
      record Deferred, step : Step, waits_on : Int32, name : String? = nil,
        writes : Array(Int64) = [] of Int64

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

    # Each note an earlier step of this compile writes, and the line of the
    # last step to write it. A read of one of them waits on that line.
    @written = {} of Int64 => Int32

    # The plan of the recipe's steps against the notebook as it is now,
    # writing nothing.
    def compile : Array(Plan::Node)
      compile_plan(@records.map(&.step))
    end

    # A fresh compile of `steps`: no note counts as written yet.
    private def compile_plan(steps : Array(Step), unset : Array(String) = [] of String) : Array(Plan::Node)
      @written = {} of Int64 => Int32
      compile_steps(steps, unset)
    end

    # Each step's node, in order. `unset` names slots no value was given
    # for: a step that reads one waits on line 0. The names steps bind
    # here are the compile's alone.
    private def compile_steps(steps : Array(Step), unset : Array(String) = [] of String) : Array(Plan::Node)
      outer = @bindings
      compile_until(steps, unset)
    ensure
      @bindings = outer if outer
    end

    # `#compile_steps`, and with `round`, a clause's steps up to the call on
    # the rest that ends them, if it has one: that call is left out, for the
    # caller to go round again with, unless it has to wait on a line. The
    # names bound here stay in `@bindings`, which that call reads. The step
    # left, or nil, is `@onward`.
    private def compile_until(steps : Array(Step), unset : Array(String), round : Bool = false) : Array(Plan::Node)
      waiting = {} of String => Int32
      unset.each { |name| waiting[name] = 0 }
      @bindings = @bindings.dup
      @onward = nil
      onward = nil.as(Step?)
      plan = [] of Plan::Node
      steps.each_with_index do |step, k|
        passing(plan) if step.rest
        if round && k == steps.size - 1 && Run.goes_on?(step) && waited_name(step, waiting).nil?
          onward = step
          next
        end
        node = compile_step(step, waiting)
        Plan.writes(node).each { |note| @written[note] = step.line }
        if name = step.bind
          bind_compiled(name, step, node, waiting)
        end
        split_compiled(step, node, waiting) unless step.split.empty?
        plan << node
      end
      @onward = onward
      plan
    end

    @onward : Step? = nil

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
      end
    end

    # The names a step splits its value into (`#split`), as `#bind_compiled`
    # binds one: each takes its part of a read, and each waits as the read
    # does when the read cannot be known yet.
    private def split_compiled(step : Step, node : Plan::Node, waiting : Hash(String, Int32)) : Nil
      if node.is_a?(Plan::Read)
        split(step, node.value).each { |part| @bindings[part.name] = part.value }
      else
        step.split.each { |name| bind_compiled(name, step, node, waiting) }
      end
    end

    private def compile_step(step : Step, waiting : Hash(String, Int32)) : Plan::Node
      if name = waited_name(step, waiting)
        return Plan::Deferred.new(step, waiting[name], name, reader?(step) ? [] of Int64 : slot_notes(step))
      end
      return compile_call(step) if step.verb_note
      return compile_read(step) if reader?(step)
      verb = verb_of(step) || return Plan::Refused.new(step, "no verb runs this step")
      args = arguments(step) || return Plan::Refused.new(step, "a value cannot be read")
      preview = @host.preview(verb, args)
      binds, bound = binding_of(step, args)
      Plan::Write.new(step, preview.changes, preview.unpredicted, preview.changes.map(&.note_id).uniq!,
        binds: binds, bound: bound)
    rescue ex : Refused | PathMissing
      Plan::Refused.new(step, "would fail: #{ex.message}", reader?(step) ? [] of Int64 : slot_notes(step))
    end

    # A read of a note an earlier step writes waits on that step; any
    # other read is read now.
    private def compile_read(step : Step) : Plan::Node
      line = slot_notes(step).compact_map { |note| @written[note]? }.max?
      return Plan::Deferred.new(step, line) if line
      value = read_set(step)
      # A split that cannot be made fails here, so the preview says so.
      split(step, value) unless step.split.empty?
      Plan::Read.new(step, value)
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
      rescue ex : TooDeep
        raise ex if @compiling > 0
        raise Refused.new(ex.message || "too deep")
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

    # A call, compiled. When the clause ends by calling itself on the rest
    # of its list, that call is the next time round here and not a call
    # inside this one, so the depth does not grow with the list. Each
    # call's plan still holds the next as its last node. A clause that calls
    # itself before its last step has to be come back to, so it does nest,
    # and stops at `LIST_DEPTH`.
    private def compile_clause(step : Step) : Plan::Call
      raise TooDeep.new(step.verb_title || step.signature.label) if @compiling >= LIST_DEPTH
      @compiling += 1
      outer = @bindings
      begin
        first = at = compile_pass(step)
        while following = @onward
          begin
            node = compile_pass(following)
          rescue ex : Refused | PathMissing
            at.plan << Plan::Refused.new(following, "would fail: #{ex.message}", slot_notes(following))
            break
          end
          at.plan << node
          at = node
        end
        first
      ensure
        @bindings = outer
        @compiling -= 1
      end
    end

    # How many calls are being compiled, one inside another.
    @compiling = 0

    # The steps of the clause `step` calls, compiled in its scope. For a
    # call to a clause for a list they are the clause for an empty list
    # when the list it is given is empty, and the clause for a list
    # otherwise, so the calls on the rest end where the list does.
    private def compile_pass(step : Step) : Plan::Call
      step.cut.try { |why| raise Refused.new(why) }
      scope = frame_bindings(step)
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
      # The caller's scope comes back in `#compile_clause`, however the
      # verb's compile ends.
      @bindings = scope
      @labels << {label || "", word}
      inner = begin
        compile_until(steps, [] of String, round: true)
      ensure
        @labels.pop
      end
      Plan::Call.new(step, inner, empty, label, word)
    end

    # How many items a list value holds, or nil for a value that is no list.
    private def list_size(value : Value?) : Int32?
      value.as?(SetValue).try(&.count)
    end

    # The notes `step`'s note slots name, those that can be read now.
    private def slot_notes(step : Step) : Array(Int64)
      step.slots.compact_map do |slot, token|
        next unless slot.kind.note?
        begin
          slot_value(slot, token).as?(Int64)
        rescue Refused | PathMissing
          nil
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
        Foresight.new(node.step, node.changes, node.unpredicted, nil, node.binds, node.bound, items: node.items)
      in Plan::Read
        Foresight.new(node.step, none, nothing, nil, node.step.bind, node.value, query: dated_query(node.step))
      in Plan::Call
        call_sight(node)
      in Plan::Unrolled
        own_sight(node, sight(node.call).copy_with(passes: node.passes.map { |pass| pass_of(pass) }, list_call: true))
      in Plan::Deferred
        reason = node.waits_on.zero? ? "needs a value for #{node.name}" : "known once line #{node.waits_on} has run"
        Foresight.new(node.step, none, nothing, reason)
      in Plan::Refused
        Foresight.new(node.step, none, nothing, node.reason, items: node.items, failed_item: node.failed_item)
      end
    end

    # A call's sight: its steps' changes in order. The first of them that
    # cannot be previewed gives the call its reason, naming its line in the
    # verb note; burl's own step, whose text is no note, gives it as is.
    # A list call is gone through pass by pass, not into each.
    private def call_sight(call : Plan::Call) : Foresight
      changes = [] of Change
      unpredicted = [] of String
      reason = nil.as(String?)
      at = call.as(Plan::Call?)
      while pass = at
        at = pass.plan.last?.as?(Plan::Call).try { |last| last if Run.goes_on?(last.step) }
        own = at ? pass.plan[0...-1] : pass.plan
        own.each do |inner|
          sight = sight(inner)
          changes.concat(sight.changes)
          unpredicted.concat(sight.unpredicted)
          reason ||= sight.reason.try { |text| inside(pass.step, sight.step, text) }
        end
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

    # Whether `step`, the last of its clause, is a call on the rest of the
    # clause's list, which a loop can take.
    def self.goes_on?(step : Step) : Bool
      step.rest && step.bind.nil? && step.split.empty?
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

    # Compiles the recipe when the run starts, against the notebook as it
    # is then (edge 2 of the form A ruling): the run follows this plan, not
    # the one a preview drew.
    private def compile_start! : Nil
      attach(@records, compile)
    end

    # A call's records, compiled when the run reaches a call its start
    # could not compile: against the notebook as it is then, and the names
    # bound where the call is made.
    private def compile_entered(record : Record) : Nil
      node = record.node
      return if node.is_a?(Plan::Call) || node.is_a?(Plan::Unrolled)
      @written = {} of Int64 => Int32
      attach([record], [compile_call(record.step)])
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

    # The list calls being compiled, innermost last, each with its line
    # and how many items it has counted; and each clause's first item.
    @counting = [] of {Int32, Int32}
    @labels = [] of {String, String}

    # One item of the innermost list call counted: its clause has compiled
    # its steps up to the call on the rest (`plan`).
    private def passing(plan : Array(Plan::Node)) : Nil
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
