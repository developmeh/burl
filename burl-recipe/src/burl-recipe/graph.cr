module BurlRecipe
  # How deep verb notes may call one another before a step is marked.
  MAX_DEPTH = 16

  # One call on a path through the graph: the verb note that calls, and the
  # line of the step that does.
  record Hop, verb : Int64, line : Int32

  # The verb notes' calls, as a graph: what a cycle passes through, whether
  # a verb reaches one, and the longest chain under a verb. Answers are
  # cached, so ask one graph per lint.
  class Graph
    def initialize(@vocabulary : Vocabulary)
      @depth = {} of Int64 => Array(Int64)
      @reaches = {} of Int64 => Bool
    end

    # The shortest cycle back to `verb`, as the hops around it, or nil.
    def cycle(verb : Int64) : Array(Hop)?
      back = {} of Int64 => Hop
      queue = Deque(Int64).new
      seen = Set(Int64).new
      visit = ->(from : Int64) do
        calls(from).each do |call|
          next if seen.includes?(call.callee)
          seen << call.callee
          back[call.callee] = Hop.new(from, call.line)
          queue << call.callee
        end
      end
      visit.call(verb)
      until queue.empty?
        at = queue.shift
        return path(back, verb) if at == verb
        visit.call(at)
      end
      nil
    end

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

    # Whether `verb`, or anything it calls, lies on a cycle.
    def reaches_cycle?(verb : Int64) : Bool
      if known = @reaches[verb]?
        return known
      end
      @reaches[verb] = true # a verb seen again while open is on a cycle
      answer = !cycle(verb).nil? || calls(verb).any? { |call| reaches_cycle?(call.callee) }
      @reaches[verb] = answer
    end

    # The longest chain of calls from `verb` down, `verb` first.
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
