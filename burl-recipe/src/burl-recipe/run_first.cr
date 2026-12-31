module BurlRecipe
  class Run
    # What a name set inside one of the note's own verbs holds in the first
    # call that sets it, in the order calls run (REVIEW 3201). `call` of
    # `calls` is that call, and `given` what it was given: the name its list
    # is split into first and the item's label, or else the verb's first
    # slot and its value. `known` has no value where the first call cannot
    # be read before a run, and says why, as a recipe's own names do.
    record FirstCall, known : Known, call : Int32, calls : Int32, given : {String, String}? = nil

    # Steps being walked: a call's, or a call that was not compiled. `mine`
    # is whether their lines are this note's.
    private class Walking
      property at = 0
      # The line of a call on the rest that was not read and comes before
      # the steps still to walk.
      property behind : Int32? = nil

      def initialize(@nodes : Array(Plan::Node), @mine : Bool, @given : {String, String}?,
                     @verb : {Int64, Int32}?)
      end

      getter verb : {Int64, Int32}?

      getter nodes : Array(Plan::Node)
      getter? mine : Bool
      getter given : {String, String}?
    end

    # `#first_calls` without a preview (REVIEW 3201, read in the
    # background): the steps compiled with each verb gone into once and no
    # call on the rest of a list, so it takes no longer for a long list. It
    # writes nothing. A value that needs a call it did not read waits on
    # that call's line. `calls` is 0 where it cannot be counted: for a verb
    # called inside a verb, or by more than one list.
    def background_first_calls : Array(FirstCall)
      @entered = Set({Int64, Int32}).new
      @skipped_call = nil
      begin
        found = [] of FirstCall
        # Carried as a preview's, so that both read a note the same.
        @host.previewing do
          plan = compile(carry: true)
          sites = sites_of(plan)
          verbs = {} of {String, Int32} => {Int64, Int32}
          found = first_calls(plan, verbs, sites).map do |first|
            count = verbs[{first.known.name, first.known.line}]?.try { |verb| sites[verb]? }
            first.copy_with(calls: {count || 0, 0}.max)
          end
        end
        found
      ensure
        @entered = nil
        @skipped_call = nil
      end
    end

    # How often each verb the recipe's own steps call is called, -1 where
    # that is not known.
    private def sites_of(plan : Array(Plan::Node)) : Hash({Int64, Int32}, Int32)
      sites = {} of {Int64, Int32} => Int32
      plan.each do |node|
        node = node.call if node.is_a?(Plan::Unrolled)
        next unless node.is_a?(Plan::Call) || node.is_a?(Plan::Deferred)
        step = node.step
        note = step.verb_note || next
        verb = {note, step.signature.line}
        more = step.list ? node.as?(Plan::Call).try(&.items) : 1
        had = sites.fetch(verb, 0)
        sites[verb] = more && had >= 0 ? had + more : -1
      end
      sites
    end

    private def items_of(call : Step, bindings : Hash(String, Value)) : Int32?
      return if call.rest
      call.list.try { |list| list_size(bindings[list.slot]?) }
    end

    # `#first_calls` of the plan the last preview made.
    getter first_calls : Array(FirstCall) = [] of FirstCall

    # One entry for each name a step of the note's own verbs sets, from
    # `plan`. Not by recursion: a list call's plan is as deep as its list is
    # long.
    #
    # A background read passes `verbs`, filled with the verb each name is
    # in, and `sites`, where a verb found called inside a verb is marked as
    # not counted.
    def first_calls(plan : Array(Plan::Node), verbs : Hash({String, Int32}, {Int64, Int32})? = nil,
                    sites : Hash({Int64, Int32}, Int32)? = nil) : Array(FirstCall)
      found = {} of {String, Int32} => FirstCall
      counts = Hash({String, Int32}, Int32).new(0)
      # The line of a step that would fail, past which nothing runs.
      stopped = nil.as(Int32?)
      walking = [Walking.new(plan, false, nil, nil)]
      while at = walking.last?
        node = at.nodes[at.at]?
        unless node
          walking.pop
          next
        end
        at.at += 1
        node = node.call if node.is_a?(Plan::Unrolled)
        if at.mine?
          names_of(node).each do |name|
            key = {name.name, name.line}
            counts[key] += 1
            next if found.has_key?(key)
            at.verb.try { |verb| verbs.try(&.[key] = verb) }
            name = Known.new(name.name, name.line, waits_on: at.behind) if at.behind
            found[key] = first_call(name, at.given, stopped)
          end
          inner = node.as?(Plan::Call) || node.as?(Plan::Deferred)
          if inner && !inner.step.rest && (note = inner.step.verb_note)
            sites.try(&.[{note, inner.step.signature.line}] = -1)
          end
        end
        case node
        when Plan::Call
          verb = node.step.verb_note.try { |id| {id, node.step.signature.line} }
          walking << Walking.new(node.plan, !node.step.local_line.nil?, node.given, verb)
        when Plan::Deferred
          at.behind ||= node.step.line if verbs && node.step.rest
          not_compiled(node.step, found, stopped) { |name, line| Known.new(name, line, waits_on: node.waits_on) }
        when Plan::Refused
          not_compiled(node.step, found, stopped) { |name, line| Known.new(name, line, reason: node.reason) }
          stopped ||= node.step.line
        end
      end
      found.map { |key, first| first.copy_with(calls: counts[key]) }
    end

    # A record being walked: whether its line is one of this note's verbs',
    # the call it is under, and the recipe's own line that call came from.
    private record Ran, record : Record, mine : Bool, under : Record?, line : Int32, given : {String, String}?

    # `#first_calls` as a run has it: each name's value from the record that
    # set it in the first call, or in the call the run is stepped into.
    # A call the run has not reached names the recipe's line it waits for.
    def first_calls_ran : Array(FirstCall)
      at = @frames.size > 1 ? @frames.last.call : nil
      found = {} of {String, Int32} => FirstCall
      shown = {} of {String, Int32} => Int32
      counts = Hash({String, Int32}, Int32).new(0)
      waiting = @records.reverse.map { |record| Ran.new(record, false, nil, record.step.line, nil) }
      while ran = waiting.pop?
        record, step = ran.record, ran.record.step
        if ran.mine
          (step.bind.try { |name| [name] } || step.split).each do |name|
            next if name == NOTHING
            key = {name, step.line}
            counts[key] += 1
            stepped = !at.nil? && ran.under.same?(at)
            next if !stepped && found.has_key?(key)
            found[key] = FirstCall.new(held(record, name, stepped ? step.line : ran.line), 1, 1, ran.given)
            shown[key] = counts[key]
          end
        end
        if record.call? && record.children.empty? && record.outcome.pending?
          not_compiled(step, found, nil) { |name, line| Known.new(name, line, waits_on: ran.line) }
          next
        end
        mine = !step.local_line.nil?
        given = node_given(record.node)
        record.children.reverse_each { |child| waiting << Ran.new(child, mine, record, ran.line, given) }
      end
      found.map { |key, first| first.copy_with(call: shown[key]? || 1, calls: {counts[key], 1}.max) }
    end

    private def node_given(node : Plan::Node?) : {String, String}?
      case node
      when Plan::Call     then node.given
      when Plan::Unrolled then node.call.given
      end
    end

    private def held(record : Record, name : String, line : Int32) : Known
      step = record.step.line
      if value = record.bindings[name]?
        return Known.new(name, step, value, fields: Known.fields_of(value, @host))
      end
      return Known.new(name, step, waits_on: line) if record.outcome.pending?
      Known.new(name, step, reason: record.reason || "line #{step} did not set it")
    end

    private def first_call(name : Known, given : {String, String}?, stopped : Int32?) : FirstCall
      return FirstCall.new(not_run(name, stopped), 1, 1) if stopped
      value = name.value
      name = name.copy_with(fields: Known.fields_of(value, @host)) if value
      FirstCall.new(name, 1, 1, given)
    end

    private def not_run(name : Known, stopped : Int32) : Known
      Known.new(name.name, name.line, reason: "not run: line #{stopped} would fail")
    end

    # A call whose steps were not compiled binds its verb's names all the
    # same, and it comes before any later call of that verb: each name it
    # would set is taken by it, with why there is no value.
    private def not_compiled(call : Step, found : Hash({String, Int32}, FirstCall), stopped : Int32?, & : String, Int32 -> Known) : Nil
      waiting = [call]
      while step = waiting.pop?
        inner = step.inner
        step.list.try { |list| inner = list.inner unless step.rest }
        inner.each do |one|
          waiting << one
          next unless step.local_line
          (one.bind.try { |name| [name] } || one.split).each do |name|
            next if name == NOTHING
            known = yield name, one.line
            found[{name, one.line}] ||= FirstCall.new(stopped ? not_run(known, stopped) : known, 1, 1)
          end
        end
      end
    end

    # What the call `pass` compiled was given. A call on the rest is never
    # the first, so none is kept for it.
    private def given_of(call : Step, bindings : Hash(String, Value), label : String?, plan : Array(Plan::Node)) : {String, String}?
      return if call.rest || call.local_line.nil?
      if list = call.list
        split = plan.each.compact_map do |node|
          next unless node.is_a?(Plan::Read)
          node.step.split.first? if node.step.slots.any? { |(_, token)| token.text == list.slot }
        end.first?
        return split && label ? {split, label} : nil
      end
      slot = call.slots.first?.try(&.[0].name) || return
      value = bindings[slot]? || return
      {slot, given_words(value)}
    end

    private def given_words(value : Value) : String
      case value
      when SetValue then value.count == 1 ? value.labels(1).first : value.noun
      when Int64    then @host.title(value) || "a note"
      else               value.to_s
      end
    end
  end
end
