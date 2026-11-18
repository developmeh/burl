module Burl
  module Recipe
    # How deep verb notes may call one another. A recipe calling a verb
    # that calls a verb is depth 2. The plan asks for "a depth cap"
    # (Linting, 2026-10-15) and names no number; this one is lane
    # recipekind's, recorded on plan 430.
    MAX_DEPTH = 16

    # One hop of a cycle: `verb` calls the next verb on its line `line`.
    record Hop, verb : Int64, line : Int32

    # The calls between verb notes, read for cycles and depth.
    #
    # Every verb on a cycle is marked, each mark naming the whole cycle
    # (Paul, review 1483 item 7: "Every verb on the cycle, each mark
    # naming the whole cycle"): the rule follows from the text alone, so
    # two offline copies agree on it.
    class Graph
      def initialize(@vocabulary : Vocabulary)
        @depth = {} of Int64 => Array(Int64)
        @reaches = {} of Int64 => Bool
      end

      # A cycle through `verb`, as each verb on it with the line of its
      # call to the next, starting at `verb`; nil when `verb` is on none.
      # The shortest one, found breadth first.
      def cycle(verb : Int64) : Array(Hop)?
        back = {} of Int64 => Hop
        queue = Deque(Int64).new
        seen = Set(Int64).new
        calls(verb).each do |call|
          next if seen.includes?(call.callee)
          seen << call.callee
          back[call.callee] = Hop.new(verb, call.line)
          queue << call.callee
        end
        until queue.empty?
          at = queue.shift
          return path(back, verb) if at == verb
          calls(at).each do |call|
            next if seen.includes?(call.callee)
            seen << call.callee
            back[call.callee] = Hop.new(at, call.line)
            queue << call.callee
          end
        end
        nil
      end

      # The cycle as `(caller, line)` pairs in call order, from `back`,
      # which maps each verb to the call that first reached it.
      private def path(back : Hash(Int64, Hop), verb : Int64) : Array(Hop)
        out = [] of Hop
        at = verb
        loop do
          step = back[at]
          out.unshift(step)
          at = step.verb
          break if at == verb
        end
        out
      end

      # Whether `verb` is on a cycle or calls, at any depth, a verb that is.
      def reaches_cycle?(verb : Int64) : Bool
        if known = @reaches[verb]?
          return known
        end
        @reaches[verb] = true # a verb seen again while open is on a cycle
        answer = !cycle(verb).nil? || calls(verb).any? { |call| reaches_cycle?(call.callee) }
        @reaches[verb] = answer
      end

      # The longest chain of verb notes `verb` starts, itself first. Only
      # asked of a verb that reaches no cycle.
      def chain(verb : Int64) : Array(Int64)
        @depth[verb] ||= begin
          longest = calls(verb).map { |call| chain(call.callee) }.max_by?(&.size) || [] of Int64
          [verb] + longest
        end
      end

      private def calls(verb : Int64) : Array(Call)
        @vocabulary.calls[verb]? || [] of Call
      end
    end
  end
end
