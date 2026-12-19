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

      # A call to a verb note, and the plan of the steps it runs.
      record Call, step : Step, plan : Array(Node)

      # A call going through a list: one pass per item, then the empty
      # clause. Nothing makes one until RL8's list clauses do.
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
      def self.writes(node : Node) : Array(Int64)
        case node
        in Write, Deferred, Refused then node.writes
        in Read                     then [] of Int64
        in Call                     then node.plan.flat_map { |inner| writes(inner) }
        in Unrolled                 then (node.passes + [node.done]).flat_map { |call| writes(call) }
        end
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
      waiting = {} of String => Int32
      unset.each { |name| waiting[name] = 0 }
      outer = @bindings
      @bindings = @bindings.dup
      plan = [] of Plan::Node
      begin
        steps.each do |step|
          node = compile_step(step, waiting)
          Plan.writes(node).each { |note| @written[note] = step.line }
          if name = step.bind
            bind_compiled(name, step, node, waiting)
          end
          split_compiled(step, node, waiting) unless step.split.empty?
          plan << node
        end
        plan
      ensure
        @bindings = outer
      end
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
      return compile_set(step, verb) if set_token(step)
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
    private def compile_call(step : Step) : Plan::Node
      scope = frame_bindings(step)
      outer = @bindings
      @bindings = scope
      inner = begin
        compile_steps(step.inner)
      ensure
        # The recipe's scope comes back however the verb's compile ends.
        @bindings = outer
      end
      Plan::Call.new(step, inner)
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
        Foresight.new(node.step, none, nothing, nil, node.step.bind, node.value)
      in Plan::Call
        call_sight(node.step, node.plan.map { |inner| sight(inner) })
      in Plan::Unrolled
        passes = (node.passes + [node.done]).map { |call| sight(call) }
        call_sight(node.call.step, passes)
      in Plan::Deferred
        reason = node.waits_on.zero? ? "needs a value for #{node.name}" : "known once line #{node.waits_on} has run"
        Foresight.new(node.step, none, nothing, reason)
      in Plan::Refused
        Foresight.new(node.step, none, nothing, node.reason, items: node.items, failed_item: node.failed_item)
      end
    end

    # A call's sight: its steps' changes in order. The first of them that
    # cannot be previewed gives the call its reason, naming its line in the
    # verb note.
    private def call_sight(step : Step, inner : Array(Foresight)) : Foresight
      reason = inner.find(&.reason).try { |sight| "line #{sight.step.line} of #{step.verb_title}: #{sight.reason}" }
      Foresight.new(step, inner.flat_map(&.changes), inner.flat_map(&.unpredicted), reason)
    end

    # Gives each record its node, and a call's record a record for each
    # node of its plan. A call that cannot be compiled yet, because it
    # waits on a line, still lists its steps as written, uncompiled, so
    # step-through can say "a verb note, 2 steps" before it is entered;
    # entering compiles them (`compile_entered`).
    private def attach(records : Array(Record), plan : Array(Plan::Node)) : Nil
      records.zip(plan) do |record, node|
        record.node = node
        if node.is_a?(Plan::Call)
          attach_call(record, node)
        elsif record.call?
          record.children = record.step.inner.map { |inner| Record.new(inner) }
        end
      end
    end

    private def attach_call(record : Record, node : Plan::Call) : Nil
      record.children = node.plan.map { |inner| Record.new(inner_step(inner)) }
      attach(record.children, node.plan)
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

    # A call's records, compiled now in the frame it opens, when the run
    # reaches a call its start could not compile.
    private def compile_entered(record : Record) : Nil
      return if record.node.is_a?(Plan::Call)
      record.children = record.step.inner.map { |inner| Record.new(inner) }
      attach(record.children, compile_plan(record.step.inner))
    end
  end
end
